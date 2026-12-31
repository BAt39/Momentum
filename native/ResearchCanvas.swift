import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ResearchBoardSummary: Codable, Identifiable {
  let id: String
  let title: String
  let revision: Int
  let created: String
  let updated: String
}
struct ResearchMark: Codable, Identifiable {
  var id = UUID().uuidString
  var kind = "rectangle"
  var x1: Double
  var y1: Double
  var x2: Double
  var y2: Double
  var color = "#E8B35D"
  var fill = false
  var stroke = true
  var lineWidth: Double = 3
}
struct ResearchNode: Codable, Identifiable {
  var id = UUID().uuidString
  var title = ""
  var body = ""
  var x: Double = 80
  var y: Double = 80
  var width: Double = 244
  var photo: String?
  var photoName: String?
  var entryId: String?
  var annotations: [ResearchMark] = []
  var height: CGFloat { photo == nil ? 154 : 294 }
}
struct ResearchEdge: Codable, Identifiable {
  var id = UUID().uuidString
  var source: String
  var target: String
  var label = ""
  // Optional on decoding for existing locally stored drafts and legacy boards.
  var style: String? = nil
  var direction: String? = nil
  var dashed: Bool? = nil
  var resolvedStyle: String { style ?? "straight" }
  var resolvedDirection: String { direction ?? "forward" }
  var isDashed: Bool { dashed ?? false }
}
struct ResearchBoard: Codable, Identifiable {
  let id: String
  var title: String
  var revision: Int
  let created: String
  var updated: String
  var nodes: [ResearchNode]
  var edges: [ResearchEdge]
}
struct ResearchFile: Decodable {
  let attachment: String
  let attachmentName: String
}

@MainActor final class ResearchWorkspaceModel: ObservableObject {
  @Published var boards: [ResearchBoardSummary] = []
  @Published var board: ResearchBoard?
  @Published var error: String?
  var saving = false
  @Published var loading = false
  var dirty = false
  @Published var conflict = false
  private var changes = 0
  private var latestRevision: Int?
  private var archiving = false
  private var scheduled: Task<Void, Never>?
  private var draftTask: Task<Void, Never>?
  private var store: Store?
  private let encoder: JSONEncoder = {
    let e = JSONEncoder()
    e.keyEncodingStrategy = .convertToSnakeCase
    return e
  }()
  private func key(_ id: String) -> String { "momentum.canvas.draft." + id }
  private func persist() {
    guard var b = board else { return }
    if !conflict { b.revision = latestRevision ?? b.revision }
    guard let data = try? encoder.encode(b) else { return }
    UserDefaults.standard.set(data, forKey: key(b.id))
  }
  private func queueDraft() {
    draftTask?.cancel()
    draftTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(110))
      guard !Task.isCancelled else { return }
      self?.persist()
    }
  }
  private func waitForSave() async {
    for _ in 0..<80 {
      if !saving { return }
      try? await Task.sleep(for: .milliseconds(75))
    }
  }
  func begin(_ store: Store) async {
    self.store = store
    await refreshList()
    if board == nil, let first = boards.first { await open(first.id) }
  }
  func refreshList() async {
    guard let store else { return }
    do {
      boards = try store.decoder.decode(
        [ResearchBoardSummary].self, from: try await store.request("canvas"))
    } catch { self.error = error.localizedDescription }
  }
  func open(_ id: String) async {
    guard let store, board?.id != id, !archiving, !loading else { return }
    // Serialize board transitions before the first suspension. The outgoing
    // board is not editable until its save and the next GET have completed.
    loading = true
    defer { loading = false }
    await waitForSave()
    guard !saving else {
      error = L("Не удалось сохранить полотно.")
      return
    }
    if dirty { guard await flush(), !dirty else { return } }
    let outgoing = board?.id
    let generation = changes
    do {
      let remote = try store.decoder.decode(
        ResearchBoard.self, from: try await store.request("canvas/" + id))
      guard !dirty, board?.id == outgoing, changes == generation else {
        persist()
        return
      }
      error = nil
      conflict = false
      dirty = false
      latestRevision = remote.revision
      if let data = UserDefaults.standard.data(forKey: key(id)),
        let draft = try? store.decoder.decode(ResearchBoard.self, from: data)
      {
        board = draft
        dirty = true
        if draft.revision != remote.revision {
          conflict = true
          error = L(
            "Есть несохранённая копия. Сначала сохрани её отдельно или открой версию сервера.")
        } else {
          schedule()
        }
      } else {
        board = remote
      }
    } catch { self.error = error.localizedDescription }
  }
  func create(_ title: String) async {
    guard let store, !archiving, !loading else { return }
    loading = true
    defer { loading = false }
    await waitForSave()
    guard !saving else {
      error = L("Не удалось сохранить полотно.")
      return
    }
    if dirty { guard await flush(), !dirty else { return } }
    let outgoing = board?.id
    let generation = changes
    do {
      let created = try store.decoder.decode(
        ResearchBoard.self,
        from: try await store.request("canvas", method: "POST", data: ["title": title]))
      guard !dirty, board?.id == outgoing, changes == generation else {
        persist()
        await refreshList()
        return
      }
      board = created
      latestRevision = created.revision
      dirty = false
      conflict = false
      error = nil
      await refreshList()
    } catch { self.error = error.localizedDescription }
  }
  func modify(_ block: (inout ResearchBoard) -> Void) {
    guard var b = board, !archiving, !loading else { return }
    block(&b)
    board = b
    changes += 1
    dirty = true
    queueDraft()
    schedule()
  }
  private func schedule() {
    scheduled?.cancel()
    scheduled = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(420))
      guard !Task.isCancelled, let self else { return }
      self.scheduled = nil
      _ = await self.flush()
    }
  }
  @discardableResult func flush() async -> Bool {
    guard dirty else { return true }
    guard !saving, !conflict, let store, var b = board else { return false }
    b.revision = latestRevision ?? b.revision
    draftTask?.cancel()
    draftTask = nil
    persist()
    let generation = changes
    saving = true
    defer { saving = false }
    do {
      let encoded = try encoder.encode(b)
      guard let payload = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
        return false
      }
      let saved = try store.decoder.decode(
        ResearchBoard.self,
        from: try await store.request("canvas/" + b.id, method: "PATCH", data: payload))
      // Revision metadata is not the canvas document. Replacing board on every
      // autosave used to re-layout the entire scroll surface and drag handles.
      latestRevision = saved.revision
      if changes == generation {
        dirty = false
        draftTask?.cancel()
        draftTask = nil
        UserDefaults.standard.removeObject(forKey: key(b.id))
        if error != nil { error = nil }
        if let i = boards.firstIndex(where: { $0.id == saved.id }), boards[i].title != saved.title {
          boards[i] = ResearchBoardSummary(
            id: saved.id, title: saved.title, revision: saved.revision, created: saved.created,
            updated: saved.updated)
        }
      } else {
        persist()
        schedule()
      }
      return true
    } catch {
      self.error = error.localizedDescription
      if error.localizedDescription.contains("другом окне") { conflict = true }
      persist()
      return false
    }
  }
  func archive() async {
    guard let store, let b = board, !archiving, !loading else { return }
    archiving = true
    defer { archiving = false }
    scheduled?.cancel()
    scheduled = nil
    draftTask?.cancel()
    draftTask = nil
    await waitForSave()
    guard !saving, board?.id == b.id else {
      error = L("Не удалось сохранить полотно.")
      return
    }
    // User explicitly confirmed deleting the board. The backend archives it,
    // never removes linked notes or photos; preserve a conflicted draft locally.
    if dirty, !conflict { _ = await flush() }
    if dirty { persist() }
    do {
      _ = try await store.request("canvas/" + b.id, method: "DELETE", data: [:])
      if !dirty { UserDefaults.standard.removeObject(forKey: key(b.id)) }
      board = nil
      latestRevision = nil
      dirty = false
      conflict = false
      error = nil
      await refreshList()
      archiving = false
      if let first = boards.first { await open(first.id) }
    } catch { self.error = error.localizedDescription }
  }
  func restoreServer() async {
    guard let store, let id = board?.id, !loading, !archiving else { return }
    loading = true
    defer { loading = false }
    await waitForSave()
    guard !saving, board?.id == id else { return }
    // A failed fetch must not destroy the only recoverable draft copy.
    do {
      let remote = try store.decoder.decode(
        ResearchBoard.self, from: try await store.request("canvas/" + id))
      guard board?.id == id else { return }
      scheduled?.cancel()
      draftTask?.cancel()
      scheduled = nil
      draftTask = nil
      UserDefaults.standard.removeObject(forKey: key(id))
      board = remote
      latestRevision = remote.revision
      dirty = false
      conflict = false
      error = nil
    } catch { self.error = error.localizedDescription }
  }
  func exportCopy() {
    guard let b = board, let data = try? encoder.encode(b) else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.json]
    panel.nameFieldStringValue = b.title + ".json"
    if panel.runModal() == .OK, let url = panel.url {
      do { try data.write(to: url, options: .atomic) } catch {
        self.error = error.localizedDescription
      }
    }
  }
  func importPhoto() async -> ResearchFile? {
    guard let store else { return nil }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.allowedContentTypes = [.image]
    guard panel.runModal() == .OK, let url = panel.url else { return nil }
    do {
      // Preserve a separate local copy; editing the note never alters the source.
      guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else {
        throw APIError(message: L("Не удалось открыть фото."))
      }
      let ratio = min(1, 2400 / max(image.size.width, image.size.height))
      let size = NSSize(
        width: max(1, image.size.width * ratio), height: max(1, image.size.height * ratio))
      let output = NSImage(size: size, flipped: false) { rect in
        image.draw(in: rect)
        return true
      }
      guard let tiff = output.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
        let png = bitmap.representation(using: .png, properties: [:]), png.count < 30 * 1024 * 1024
      else { throw APIError(message: L("Фотография слишком большая.")) }
      let file: [String: Any] = [
        "name": url.deletingPathExtension().lastPathComponent + ".png", "type": "image/png",
        "data": png.base64EncodedString(),
      ]
      return try store.decoder.decode(
        ResearchFile.self,
        from: try await store.request("canvas/photo", method: "POST", data: ["file": file]))
    } catch {
      self.error = error.localizedDescription
      return nil
    }
  }
}
private func researchColor(_ c: Color) -> String {
  let n = NSColor(c).usingColorSpace(.sRGB) ?? NSColor.white
  return String(
    format: "#%02X%02X%02X", Int(n.redComponent * 255), Int(n.greenComponent * 255),
    Int(n.blueComponent * 255))
}
private func researchArrow(_ a: CGPoint, _ b: CGPoint, head: CGFloat = 10) -> Path {
  var p = Path()
  p.move(to: a)
  p.addLine(to: b)
  let angle = atan2(b.y - a.y, b.x - a.x)
  p.move(to: CGPoint(x: b.x - head * cos(angle - .pi / 6), y: b.y - head * sin(angle - .pi / 6)))
  p.addLine(to: b)
  p.addLine(to: CGPoint(x: b.x - head * cos(angle + .pi / 6), y: b.y - head * sin(angle + .pi / 6)))
  return p
}
private func drawMarks(_ ctx: GraphicsContext, _ size: CGSize, _ marks: [ResearchMark]) {
  for mark in marks {
    let a = CGPoint(x: mark.x1 * size.width, y: mark.y1 * size.height)
    let b = CGPoint(x: mark.x2 * size.width, y: mark.y2 * size.height)
    let c = Color(hex: mark.color)
    if mark.kind == "rectangle" {
      let rect = CGRect(
        x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
      let p = Path(rect)
      if mark.fill { ctx.fill(p, with: .color(c.opacity(0.32))) }
      if mark.stroke { ctx.stroke(p, with: .color(c), lineWidth: mark.lineWidth) }
    } else {
      ctx.stroke(
        researchArrow(a, b, head: max(9, mark.lineWidth * 3)), with: .color(c),
        style: StrokeStyle(lineWidth: mark.lineWidth, lineCap: .round, lineJoin: .round))
    }
  }
}

struct ResearchPhoto: View {
  let file: String
  let marks: [ResearchMark]
  @State var image: NSImage?
  @State var unavailable = false
  var body: some View {
    GeometryReader { geo in
      if let img = image {
        let ratio = min(
          geo.size.width / max(1, img.size.width), geo.size.height / max(1, img.size.height))
        let w = img.size.width * ratio
        let h = img.size.height * ratio
        ZStack {
          Image(nsImage: img).resizable().frame(width: w, height: h)
          Canvas { ctx, size in drawMarks(ctx, size, marks) }.frame(width: w, height: h)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if unavailable {
        Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary).frame(
          maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }.task(id: file) {
      image = nil
      unavailable = false
      do {
        let (data, response) = try await URLSession.shared.data(from: pathURL("files/" + file))
        if (response as? HTTPURLResponse)?.statusCode == 200 { image = NSImage(data: data) }
        unavailable = image == nil
      } catch { unavailable = true }
    }
  }
}
struct ResearchAnnotationEditor: View {
  let file: String
  let original: [ResearchMark]
  let apply: ([ResearchMark]) -> Void
  @Environment(\.dismiss) var dismiss
  @State var image: NSImage?
  @State var marks: [ResearchMark] = []
  @State var draft: ResearchMark?
  @State var kind = "rectangle"
  @State var color = Color(hex: "#E8B35D")
  @State var fill = false
  @State var stroke = true
  @State var width: Double = 3
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Heading(
          title: L("Разметка фото"), subtitle: L("Оригинал сохраняется. Пометки можно изменить."))
        Spacer()
        Button(L("Отмена")) { dismiss() }.buttonStyle(MomentumGlassStyle())
        Button(L("Готово")) {
          apply(marks)
          dismiss()
        }.buttonStyle(MomentumPrimaryStyle())
      }.padding(20)
      HStack(spacing: 14) {
        MomentumTabs(
          selection: $kind, items: [("rectangle", L("Прямоугольник")), ("arrow", L("Стрелка"))],
          compact: true)
        ColorPicker(L("Цвет"), selection: $color, supportsOpacity: false).labelsHidden()
        Toggle(L("Заливка"), isOn: $fill).disabled(kind == "arrow").toggleStyle(.checkbox)
        Toggle(L("Обводка"), isOn: $stroke).disabled(kind == "arrow").toggleStyle(.checkbox)
        Slider(value: $width, in: 1...12, step: 1).frame(width: 85).help(L("Толщина линии"))
        Spacer()
        Button {
          if !marks.isEmpty { marks.removeLast() }
        } label: {
          Image(systemName: "arrow.uturn.backward")
        }.disabled(marks.isEmpty).help(L("Отменить пометку"))
        Button {
          marks = []
        } label: {
          Image(systemName: "trash")
        }.disabled(marks.isEmpty).help(L("Очистить пометки"))
      }.padding(.horizontal, 20).padding(.bottom, 12)
      Line()
      GeometryReader { geo in
        if let img = image {
          let scale = min(
            (geo.size.width - 32) / max(1, img.size.width),
            (geo.size.height - 32) / max(1, img.size.height))
          let w = max(1, img.size.width * scale)
          let h = max(1, img.size.height * scale)
          ZStack {
            Image(nsImage: img).resizable().frame(width: w, height: h)
            Canvas { ctx, size in drawMarks(ctx, size, marks + (draft.map { [$0] } ?? [])) }.frame(
              width: w, height: h)
          }
          .frame(width: w, height: h).contentShape(Rectangle()).gesture(
            DragGesture(minimumDistance: 1).onChanged { value in
              let a = CGPoint(
                x: min(1, max(0, value.startLocation.x / w)),
                y: min(1, max(0, value.startLocation.y / h)))
              let b = CGPoint(
                x: min(1, max(0, value.location.x / w)), y: min(1, max(0, value.location.y / h)))
              draft = ResearchMark(
                kind: kind, x1: a.x, y1: a.y, x2: b.x, y2: b.y, color: researchColor(color),
                fill: fill, stroke: kind == "arrow" || stroke, lineWidth: width)
            }.onEnded { _ in
              if let d = draft, d.fill || d.stroke, hypot(d.x2 - d.x1, d.y2 - d.y1) > 0.003 {
                marks.append(d)
              }
              draft = nil
            }
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }.background(Color.black.opacity(0.45))
      HStack {
        Text(L("Перетащи курсор по изображению, чтобы добавить фигуру.")).font(.caption)
          .foregroundStyle(.secondary)
        Spacer()
        Text("\(marks.count)").font(.caption.monospacedDigit())
      }.padding(15)
    }.frame(minWidth: 760, minHeight: 520).frame(idealWidth: 900, idealHeight: 650)
      .task {
        marks = original
        do {
          let (data, response) = try await URLSession.shared.data(from: pathURL("files/" + file))
          if (response as? HTTPURLResponse)?.statusCode == 200 { image = NSImage(data: data) }
        } catch {}
      }
  }
}

enum ResearchLayout {
  static let grid: Double = 24
  static let bound: Double = 8000
  static func snap(_ value: Double, enabled: Bool) -> Double {
    min(bound, max(0, enabled ? (value / grid).rounded() * grid : value))
  }
  static func insertionPoint(_ nodes: [ResearchNode]) -> CGPoint? {
    // Reserve a photo-height slot, so attaching a reference later does not collide.
    let occupied = nodes.map {
      CGRect(x: $0.x - 14, y: $0.y - 14, width: $0.width + 28, height: Double($0.height) + 28)
    }
    for step in [320.0, 96.0] {
      for y in stride(from: 80.0, through: bound - 294, by: step) {
        for x in stride(from: 80.0, through: bound - 244, by: step) {
          let rect = CGRect(x: x, y: y, width: 244, height: 294)
          if !occupied.contains(where: { $0.intersects(rect) }) { return CGPoint(x: x, y: y) }
        }
      }
    }
    return nil
  }
  static func positions(_ nodes: [ResearchNode], edges: [ResearchEdge], kind: String) -> [String:
    CGPoint]?
  {
    guard !nodes.isEmpty else { return [:] }
    let gap: Double = 84
    let minX = nodes.map(\.x).min() ?? 80
    let minY = nodes.map(\.y).min() ?? 80
    let order = nodes.sorted { a, b in
      if kind == "row" { return a.x == b.x ? a.y < b.y : a.x < b.x }
      if kind == "column" { return a.y == b.y ? a.x < b.x : a.y < b.y }
      return a.y == b.y ? a.x < b.x : a.y < b.y
    }
    var result: [String: CGPoint] = [:]
    if kind == "row" || kind == "column" {
      var offset: Double = 0
      let last = order.dropLast().reduce(0.0) { sum, n in
        sum + (kind == "row" ? n.width : Double(n.height)) + gap
      }
      guard last <= bound else { return nil }
      let start = kind == "row" ? min(minX, bound - last) : min(minY, bound - last)
      for n in order {
        result[n.id] =
          kind == "row" ? CGPoint(x: start + offset, y: minY) : CGPoint(x: minX, y: start + offset)
        offset += (kind == "row" ? n.width : Double(n.height)) + gap
      }
      return result
    }
    let maxWidth = nodes.map(\.width).max() ?? 244
    let maxHeight = nodes.map { Double($0.height) }.max() ?? 154
    let xStep = maxWidth + gap
    let yStep = maxHeight + gap
    if kind == "connected" {
      // Deterministic breadth-first tree layout. Disconnected components get their own starting level.
      let ids = Set(nodes.map(\.id))
      let valid = edges.filter { ids.contains($0.source) && ids.contains($0.target) }
      let incoming = Set(valid.map(\.target))
      var levels: [String: Int] = [:]
      var queue: [String] = []
      let roots = order.filter { !incoming.contains($0.id) }
      for root in roots {
        levels[root.id] = 0
        queue.append(root.id)
      }
      func flood() {
        var cursor = 0
        while cursor < queue.count {
          let source = queue[cursor]
          cursor += 1
          for edge in valid where edge.source == source && levels[edge.target] == nil {
            levels[edge.target] = (levels[source] ?? 0) + 1
            queue.append(edge.target)
          }
        }
        queue.removeAll()
      }
      flood()
      for node in order where levels[node.id] == nil {
        levels[node.id] = 0
        queue = [node.id]
        flood()
      }
      let groups = Dictionary(grouping: order) { levels[$0.id] ?? 0 }
      let xRange = Double(groups.keys.max() ?? 0) * xStep
      let yRange = Double(max(0, (groups.values.map(\.count).max() ?? 1) - 1)) * yStep
      if xRange <= bound && yRange <= bound {
        let baseX = min(minX, bound - xRange)
        let baseY = min(minY, bound - yRange)
        for (level, group) in groups {
          for (i, n) in group.enumerated() {
            result[n.id] = CGPoint(x: baseX + Double(level) * xStep, y: baseY + Double(i) * yStep)
          }
        }
        return result
      }
    }
    // Grid fallback also handles large or cyclic boards, without exceeding the server's coordinate bound.
    let maxCols = max(1, Int(bound / xStep) + 1)
    let maxRows = max(1, Int(bound / yStep) + 1)
    let cols = min(
      maxCols,
      max(Int(ceil(sqrt(Double(nodes.count)))), Int(ceil(Double(nodes.count) / Double(maxRows)))))
    let rows = Int(ceil(Double(nodes.count) / Double(cols)))
    let xRange = Double(cols - 1) * xStep
    let yRange = Double(rows - 1) * yStep
    guard xRange <= bound && yRange <= bound else { return nil }
    let baseX = min(minX, bound - xRange)
    let baseY = min(minY, bound - yRange)
    for (i, n) in order.enumerated() {
      result[n.id] = CGPoint(
        x: baseX + Double(i % cols) * xStep, y: baseY + Double(i / cols) * yStep)
    }
    return result
  }
}
private struct ResearchEdgeRoute {
  let path: Path
  let label: CGPoint
  static func build(from a: CGRect, to b: CGRect, style: String, direction: String, zoom: CGFloat)
    -> ResearchEdgeRoute
  {
    let ac = CGPoint(x: a.midX, y: a.midY)
    let bc = CGPoint(x: b.midX, y: b.midY)
    let dx = bc.x - ac.x
    let dy = bc.y - ac.y
    let horizontal = abs(dx) >= abs(dy)
    let sign: CGFloat = horizontal ? (dx >= 0 ? 1 : -1) : (dy >= 0 ? 1 : -1)
    // Straight edges meet the real intersection of the ray and rectangular card; bends use face centres.
    let start: CGPoint
    let end: CGPoint
    if style == "straight" {
      let t1 = min((a.width / 2) / max(abs(dx), 0.001), (a.height / 2) / max(abs(dy), 0.001))
      let t2 = min((b.width / 2) / max(abs(dx), 0.001), (b.height / 2) / max(abs(dy), 0.001))
      start = CGPoint(x: ac.x + dx * t1, y: ac.y + dy * t1)
      end = CGPoint(x: bc.x - dx * t2, y: bc.y - dy * t2)
    } else if horizontal {
      start = CGPoint(x: ac.x + sign * a.width / 2, y: ac.y)
      end = CGPoint(x: bc.x - sign * b.width / 2, y: bc.y)
    } else {
      start = CGPoint(x: ac.x, y: ac.y + sign * a.height / 2)
      end = CGPoint(x: bc.x, y: bc.y - sign * b.height / 2)
    }
    var p = Path()
    p.move(to: start)
    let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
    var first = start
    var last = end
    if style == "curve" {
      first = horizontal ? CGPoint(x: mid.x, y: start.y) : CGPoint(x: start.x, y: mid.y)
      last = horizontal ? CGPoint(x: mid.x, y: end.y) : CGPoint(x: end.x, y: mid.y)
      p.addCurve(to: end, control1: first, control2: last)
    } else if style == "elbow" {
      first = horizontal ? CGPoint(x: mid.x, y: start.y) : CGPoint(x: start.x, y: mid.y)
      last = horizontal ? CGPoint(x: mid.x, y: end.y) : CGPoint(x: end.x, y: mid.y)
      p.addLine(to: first)
      p.addLine(to: last)
      p.addLine(to: end)
    } else {
      first = end
      last = start
      p.addLine(to: end)
    }
    func head(at point: CGPoint, from tail: CGPoint) {
      let theta = atan2(point.y - tail.y, point.x - tail.x)
      let r = max(6, zoom * 9)
      p.move(
        to: CGPoint(x: point.x - r * cos(theta - .pi / 6), y: point.y - r * sin(theta - .pi / 6)))
      p.addLine(to: point)
      p.addLine(
        to: CGPoint(x: point.x - r * cos(theta + .pi / 6), y: point.y - r * sin(theta + .pi / 6)))
    }
    if direction != "none" { head(at: end, from: last) }
    if direction == "both" { head(at: start, from: first) }
    return ResearchEdgeRoute(path: p, label: mid)
  }
}
private let researchStyles = [
  ("straight", "Прямая", "line.diagonal"),
  ("curve", "Плавная", "point.topleft.down.to.point.bottomright.curvepath"),
  ("elbow", "Угловая", "arrow.turn.down.right"),
]
private let researchDirections = [
  ("forward", "К цели", "arrow.right"), ("both", "Двусторонняя", "arrow.left.and.right"),
  ("none", "Без стрелок", "minus"),
]

struct ResearchCanvasScreen: View {
  @ObservedObject var store: Store
  let snapshot: Snapshot
  let openEntry: (Entry) -> Void
  @StateObject private var model = ResearchWorkspaceModel()
  @State var selected: String?
  @State var selectedEdge: String?
  @State var multi = Set<String>()
  @State var linking: String?
  @State var zoom: Double = 0.85
  @State var snap = true
  @State var showInspector = true
  @State var graphMode = false
  @State var defaultStyle = "curve"
  @State var defaultDirection = "forward"
  @State var defaultDashed = false
  @State private var boardActions = false
  @State var editing: ResearchNode?
  @State var annotating: ResearchNode?
  @State var newBoard = false
  @State var boardName = ""
  @State var rename = false
  @State var pickEntry = false
  @State var query = ""
  @State var deleteBoard = false
  @State var deleteNode: ResearchNode?
  @State var dragID: String?
  @State var dragDelta: CGSize = .zero
  @State var undoLayout: (board: String, positions: [String: CGPoint])?
  @State var notice: String?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("momentum.canvas.gridVisible.v1") private var gridVisible = true
  var activeNode: ResearchNode? { model.board?.nodes.first { $0.id == selected } }
  var activeEdge: ResearchEdge? { model.board?.edges.first { $0.id == selectedEdge } }
  var body: some View {
    VStack(spacing: 0) {
      header.disabled(model.loading)
      Line()
      if let b = model.board {
        if let e = model.error { errorBanner(e) }
        if let notice {
          HStack {
            Image(systemName: "exclamationmark.circle")
            Text(notice)
            Spacer()
            Button {
              self.notice = nil
            } label: {
              Image(systemName: "xmark")
            }.buttonStyle(.plain)
          }.font(.caption).padding(10).background(Color.orange.opacity(0.1))
        }
        if linking != nil {
          HStack {
            Label(
              L("Нажми на другую карточку, чтобы провести стрелку."), systemImage: "arrow.right")
            Spacer()
            Button(L("Отмена")) { linking = nil }.buttonStyle(.plain)
          }.font(.caption).padding(9).background(accent.opacity(0.10))
        }
        workspace(b).disabled(model.loading).allowsHitTesting(!model.loading)
          .overlay {
            if model.loading {
              ZStack {
                ink.opacity(0.30)
                ProgressView().padding(20).background(
                  .regularMaterial, in: RoundedRectangle(cornerRadius: 12))
              }.allowsHitTesting(true)
            }
          }
      } else if model.loading {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        CanvasEmptyState(
          error: model.error,
          create: {
            boardName = ""
            newBoard = true
          })
      }
    }
    .background(ink)
    .task { await model.begin(store) }
    .onDisappear { Task { _ = await model.flush() } }
    .onChange(of: store.online) { _, online in
      if online && model.dirty { Task { _ = await model.flush() } }
    }
    .onChange(of: model.board?.id) { _, _ in
      clearSelection()
      undoLayout = nil
      graphMode = false
      notice = nil
    }
    .momentumSheet(isPresented: $newBoard) {
      nameSheet(title: L("Новое полотно"), save: { Task { await model.create(boardName) } })
    }
    .momentumSheet(isPresented: $rename) {
      nameSheet(title: L("Переименовать полотно"), save: { model.modify { $0.title = boardName } })
    }
    .momentumSheet(item: $editing) { node in
      ResearchCardEditor(node: node, apply: { saveNode($0) }, upload: { await model.importPhoto() })
    }
    .momentumSheet(item: $annotating) { node in
      if let photo = node.photo {
        ResearchAnnotationEditor(
          file: photo, original: node.annotations,
          apply: { marks in
            model.modify { b in
              if let index = b.nodes.firstIndex(where: { $0.id == node.id }) {
                b.nodes[index].annotations = marks
              }
            }
          })
      }
    }
    .momentumSheet(isPresented: $pickEntry) { entrySheet }
    .momentumConfirmation(
      L("Убрать карточку с полотна?"),
      isPresented: Binding(get: { deleteNode != nil }, set: { if !$0 { deleteNode = nil } }),
      message: L("Исходная заметка и фотография останутся на месте."), confirm: L("Убрать карточку")
    ) {
      if let n = deleteNode {
        model.modify {
          $0.nodes.removeAll { $0.id == n.id }
          $0.edges.removeAll { $0.source == n.id || $0.target == n.id }
        }
        clearSelection()
      }
      deleteNode = nil
    }
    .momentumConfirmation(
      momentumIsEnglish() ? "Delete canvas?" : "Удалить полотно?", isPresented: $deleteBoard,
      message: L("Исходные заметки и вложения не удаляются."), confirm: L("Удалить")
    ) { Task { await model.archive() } }
  }
  var header: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        Text("Canvas").font(.system(size: 26, weight: .semibold)).tracking(-0.7)
        if let b = model.board {
          HStack(spacing: 5) {
            MomentumDropdown(
              title: L("Полотно"),
              selection: Binding(get: { b.id }, set: { id in Task { await model.open(id) } }),
              items: model.boards.map { ($0.id, $0.id == b.id ? b.title : $0.title) }, compact: true
            ).frame(maxWidth: 200)
            Button {
              boardActions.toggle()
            } label: {
              Image(systemName: "ellipsis").frame(width: 30, height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false))
              .momentumPopover(isPresented: $boardActions, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 9) {
                  MomentumModalHeader(
                    title: b.title, close: { boardActions = false }, compact: true)
                  Button {
                    boardName = b.title
                    boardActions = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { rename = true }
                  } label: {
                    Label(L("Переименовать"), systemImage: "pencil").frame(
                      maxWidth: .infinity, alignment: .leading
                    ).padding(5).contentShape(Rectangle())
                  }.buttonStyle(.plain)
                  Button {
                    boardActions = false
                    model.exportCopy()
                  } label: {
                    Label(L("Сохранить копию"), systemImage: "square.and.arrow.down").frame(
                      maxWidth: .infinity, alignment: .leading
                    ).padding(5).contentShape(Rectangle())
                  }.buttonStyle(.plain)
                  Line()
                  Button {
                    boardActions = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { deleteBoard = true }
                  } label: {
                    Label(
                      momentumIsEnglish() ? "Delete canvas" : "Удалить полотно",
                      systemImage: "trash"
                    ).frame(maxWidth: .infinity, alignment: .leading).padding(5).contentShape(
                      Rectangle())
                  }.buttonStyle(.plain).foregroundStyle(dangerText)
                }.padding(16).frame(width: 245)
              }
          }
        } else {
          EmptyView()
        }
      }
      Spacer(minLength: 4)
      if model.board != nil {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 6) {
            modePicker
            Button {
              newCard()
            } label: {
              Label(L("Карточка"), systemImage: "plus")
            }.buttonStyle(MomentumPrimaryStyle())
            Button {
              boardName = ""
              newBoard = true
            } label: {
              Image(systemName: "folder.badge.plus")
            }.buttonStyle(MomentumGlassStyle()).help(L("Новое полотно"))
          }
          HStack(spacing: 6) {
            modePicker
            Button {
              newCard()
            } label: {
              Image(systemName: "plus")
            }.buttonStyle(MomentumPrimaryStyle()).help(L("Карточка"))
            Button {
              boardName = ""
              newBoard = true
            } label: {
              Image(systemName: "folder.badge.plus")
            }.buttonStyle(MomentumGlassStyle()).help(L("Новое полотно"))
          }
        }
      } else {
        EmptyView()
      }
    }.padding(.horizontal, 18).padding(.vertical, 13).background(ink)
  }
  var modePicker: some View {
    MomentumTabs(
      selection: $graphMode, items: [(false, L("Полотно")), (true, L("Граф"))], compact: true
    ).fixedSize(horizontal: true, vertical: false)
  }
  func errorBanner(_ e: String) -> some View {
    HStack {
      Image(systemName: "exclamationmark.triangle")
      Text(e).font(.caption)
      Spacer()
      if model.conflict {
        Button(L("Сохранить копию")) { model.exportCopy() }
        Button(L("Открыть версию сервера")) { Task { await model.restoreServer() } }
      } else {
        Button(L("Повторить")) { Task { _ = await model.flush() } }
      }
    }.padding(9).background(Color.orange.opacity(0.12))
  }
  func workspace(_ b: ResearchBoard) -> some View {
    GeometryReader { geo in
      let wide = geo.size.width >= 720
      HStack(spacing: 0) {
        toolRail(b)
        Rectangle().fill(hairline).frame(width: 1)
        ZStack(alignment: .topLeading) {
          boardView(b)
          zoomBar(
            b,
            viewport: CGSize(
              width: max(200, geo.size.width - 55 - (wide && showInspector ? 281 : 0)),
              height: geo.size.height)
          ).padding(12)
          if wide || !showInspector {
            VStack {
              Spacer()
              HStack {
                Spacer()
                miniMap(b)
              }
            }.padding(14)
          }
          if !wide && showInspector && (selected != nil || selectedEdge != nil) {
            HStack(spacing: 0) {
              Spacer()
              inspector(b).frame(width: min(280, max(180, geo.size.width - 100))).background(ink)
                .overlay(Rectangle().stroke(hairline, lineWidth: 1))
            }
          }
        }
        if wide && showInspector {
          Rectangle().fill(hairline).frame(width: 1)
          inspector(b).frame(width: 280)
        }
      }
    }
  }
  func toolRail(_ b: ResearchBoard) -> some View {
    VStack(spacing: 8) {
      railButton("cursorarrow", L("Выбрать"), active: linking == nil) { linking = nil }
      railButton("note.text.badge.plus", L("Добавить карточку")) { newCard() }
      railButton("photo.badge.plus", L("Добавить фото")) { addPhotoCard() }
      railButton("link.badge.plus", L("Привязать запись")) {
        if (model.board?.nodes.count ?? 0) < 250 {
          query = ""
          pickEntry = true
        } else {
          notice = L("Полотно слишком большое")
        }
      }
      Divider().padding(.vertical, 3)
      railButton(
        "arrow.up.right", L("Связать"), active: linking != nil, disabled: activeNode == nil
      ) { if let selected { linking = linking == selected ? nil : selected } }
      Menu {
        ForEach(researchStyles, id: \.0) { item in
          Button {
            defaultStyle = item.0
          } label: {
            Label(L(item.1), systemImage: defaultStyle == item.0 ? "checkmark" : "line.diagonal")
          }
        }
        Divider()
        ForEach(researchDirections, id: \.0) { item in
          Button {
            defaultDirection = item.0
          } label: {
            Label(L(item.1), systemImage: defaultDirection == item.0 ? "checkmark" : "arrow.right")
          }
        }
        Toggle(L("Пунктир"), isOn: $defaultDashed)
      } label: {
        Image(systemName: "scribble.variable").frame(width: 34, height: 30)
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).help(L("Вид новых связей"))
        .accessibilityLabel(L("Вид новых связей"))
      Divider().padding(.vertical, 3)
      Menu {
        Button(L("В ряд")) { applyLayout("row", b) }
        Button(L("В столбец")) { applyLayout("column", b) }
        Button(L("Ровная сетка")) { applyLayout("grid", b) }
        Button(L("По связям")) { applyLayout("connected", b) }
        if multi.count > 1 {
          Text(L("Выбранные карточки") + " · " + String(multi.count))
        } else {
          Text(L("Все карточки"))
        }
        Divider()
        Button(L("Отменить расположение")) { restoreLayout(b) }.disabled(undoLayout?.board != b.id)
      } label: {
        Image(systemName: "rectangle.3.group").frame(width: 34, height: 30)
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).help(L("Автовыравнивание"))
        .accessibilityLabel(L("Автовыравнивание"))
      railButton("square.grid.3x3", L("Привязка к сетке"), active: snap) { snap.toggle() }
      railButton("circle.grid.3x3", L("Показать сетку"), active: gridVisible) {
        gridVisible.toggle()
      }
      railButton(
        "arrow.uturn.backward", L("Отменить расположение"), disabled: undoLayout?.board != b.id
      ) { restoreLayout(b) }
      railButton("sidebar.right", L("Инспектор"), active: showInspector) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.20)) { showInspector.toggle() }
      }
      Spacer(minLength: 6)
    }.padding(.horizontal, 8).padding(.vertical, 10).frame(width: 54).background(ink)
  }
  func railButton(
    _ icon: String, _ title: String, active: Bool = false, disabled: Bool = false,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 15, weight: .medium)).frame(width: 36, height: 36)
        .foregroundStyle(active ? uiTone : .secondary).background(
          active ? uiTone.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 7)
        ).overlay(alignment: .bottom) {
          Rectangle().fill(active ? accent : .clear).frame(width: 18, height: 2).padding(.bottom, 3)
        }.animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: active)
    }.buttonStyle(.plain).disabled(disabled).help(title).accessibilityLabel(title)
  }
  func initialNode() -> ResearchNode? {
    guard let b = model.board, b.nodes.count < 250, let p = ResearchLayout.insertionPoint(b.nodes)
    else {
      notice = L("Полотно слишком большое")
      return nil
    }
    return ResearchNode(title: "", body: "", x: p.x, y: p.y)
  }
  func newCard() { if let n = initialNode() { editing = n } }
  func addPhotoCard() {
    guard var n = initialNode(), let boardID = model.board?.id, !model.loading else { return }
    Task {
      if let f = await model.importPhoto(), model.board?.id == boardID, !model.loading {
        n.title = f.attachmentName
        n.photo = f.attachment
        n.photoName = f.attachmentName
        editing = n
      }
    }
  }
  func saveNode(_ n: ResearchNode) {
    model.modify { b in
      if let i = b.nodes.firstIndex(where: { $0.id == n.id }) {
        b.nodes[i] = n
      } else {
        b.nodes.append(n)
      }
    }
    selected = n.id
    multi = [n.id]
    selectedEdge = nil
    showInspector = true
  }
  func clearSelection() {
    selected = nil
    selectedEdge = nil
    multi = []
    linking = nil
  }
  func selectNode(_ n: ResearchNode) {
    if let source = linking, source != n.id {
      if let old = model.board?.edges.first(where: { $0.source == source && $0.target == n.id }) {
        selectEdge(old)
        linking = nil
        return
      }
      guard (model.board?.edges.count ?? 0) < 1000 else {
        notice = L("Полотно слишком большое")
        linking = nil
        return
      }
      let edge = ResearchEdge(
        source: source, target: n.id, style: defaultStyle, direction: defaultDirection,
        dashed: defaultDashed)
      model.modify { $0.edges.append(edge) }
      linking = nil
      selectEdge(edge)
      return
    }
    selectedEdge = nil
    if NSEvent.modifierFlags.contains(.shift) {
      if multi.contains(n.id) {
        multi.remove(n.id)
        selected = multi.sorted().first
      } else {
        multi.insert(n.id)
        selected = n.id
      }
    } else {
      selected = n.id
      multi = [n.id]
    }
    showInspector = true
  }
  func selectEdge(_ e: ResearchEdge) {
    selectedEdge = e.id
    selected = nil
    multi = []
    linking = nil
    showInspector = true
  }
  func applyLayout(_ kind: String, _ b: ResearchBoard) {
    let nodes = multi.count > 1 ? b.nodes.filter { multi.contains($0.id) } : b.nodes
    guard let points = ResearchLayout.positions(nodes, edges: b.edges, kind: kind) else {
      notice = L("Слишком много карточек для одной линии. Выбери часть или используй сетку.")
      return
    }
    undoLayout = (
      b.id, Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, CGPoint(x: $0.x, y: $0.y)) })
    )
    notice = nil
    graphMode = false
    model.modify { board in
      for i in board.nodes.indices {
        if let p = points[board.nodes[i].id] {
          board.nodes[i].x = p.x
          board.nodes[i].y = p.y
        }
      }
    }
  }
  func restoreLayout(_ b: ResearchBoard) {
    guard let undo = undoLayout, undo.board == b.id else { return }
    model.modify { board in
      for i in board.nodes.indices {
        if let p = undo.positions[board.nodes[i].id] {
          board.nodes[i].x = p.x
          board.nodes[i].y = p.y
        }
      }
    }
    undoLayout = nil
  }
  func nodeOrigin(_ n: ResearchNode) -> CGPoint {
    CGPoint(
      x: n.x + (dragID == n.id ? dragDelta.width / zoom : 0),
      y: n.y + (dragID == n.id ? dragDelta.height / zoom : 0))
  }
  func nodeRect(_ n: ResearchNode) -> CGRect {
    let origin = nodeOrigin(n)
    if graphMode {
      return CGRect(
        x: (origin.x + n.width / 2 - 13) * zoom, y: (origin.y + n.height / 2 - 13) * zoom,
        width: 26 * zoom, height: 26 * zoom)
    }
    return CGRect(
      x: origin.x * zoom, y: origin.y * zoom, width: n.width * zoom, height: n.height * zoom)
  }
  func boardView(_ b: ResearchBoard) -> some View {
    let width = max(1000, (b.nodes.map { $0.x + $0.width }.max() ?? 0) + 180)
    let height = max(700, (b.nodes.map { $0.y + Double($0.height) }.max() ?? 0) + 180)
    return GeometryReader { viewport in
      let canvasWidth = max(viewport.size.width, width * zoom)
      let canvasHeight = max(viewport.size.height, height * zoom)
      ScrollView([.horizontal, .vertical], showsIndicators: true) {
        ZStack(alignment: .topLeading) {
          ResearchCanvasSurface(zoom: zoom, gridVisible: gridVisible)
            .contentShape(Rectangle()).onTapGesture { clearSelection() }
          Canvas { ctx, _ in
            let indexed = Dictionary(uniqueKeysWithValues: b.nodes.map { ($0.id, $0) })
            for e in b.edges {
              guard let a = indexed[e.source], let z = indexed[e.target] else { continue }
              let route = ResearchEdgeRoute.build(
                from: nodeRect(a), to: nodeRect(z), style: e.resolvedStyle,
                direction: e.resolvedDirection, zoom: zoom)
              let focus = selectedEdge == e.id || selected == e.source || selected == e.target
              ctx.stroke(
                route.path, with: .color(focus ? accent.opacity(0.85) : uiTone.opacity(0.35)),
                style: StrokeStyle(
                  lineWidth: selectedEdge == e.id ? 2.4 : 1.5, lineCap: .round, lineJoin: .round,
                  dash: e.isDashed ? [5, 4] : []))
            }
          }.allowsHitTesting(false)
          ForEach(b.edges) { e in
            if let a = b.nodes.first(where: { $0.id == e.source }),
              let z = b.nodes.first(where: { $0.id == e.target })
            {
              let route = ResearchEdgeRoute.build(
                from: nodeRect(a), to: nodeRect(z), style: e.resolvedStyle,
                direction: e.resolvedDirection, zoom: zoom)
              Button {
                selectEdge(e)
              } label: {
                if e.label.isEmpty {
                  Circle().fill(selectedEdge == e.id ? accent : uiTone.opacity(0.48)).frame(
                    width: 6, height: 6
                  ).padding(6).background(momentumThemeColor("191D20", "F6F7F2"), in: Circle())
                } else {
                  Text(e.label).font(.system(size: max(10, 11 * zoom), weight: .medium)).lineLimit(
                    1
                  ).truncationMode(.tail).frame(
                    width: min(
                      170,
                      max(
                        12,
                        ceil(
                          (e.label as NSString).size(withAttributes: [
                            .font: NSFont.systemFont(ofSize: max(10, 11 * zoom), weight: .medium)
                          ]).width) + 1))
                  ).foregroundStyle(selectedEdge == e.id ? accent : .secondary).padding(
                    .horizontal, 7
                  ).padding(.vertical, 4).background(
                    momentumThemeColor("16191B", "F9FAF7"), in: RoundedRectangle(cornerRadius: 5)
                  ).overlay(
                    RoundedRectangle(cornerRadius: 5).stroke(
                      selectedEdge == e.id ? accent.opacity(0.65) : hairline))
                }
              }.buttonStyle(.plain).help(
                L("Связь") + " · " + (e.label.isEmpty ? L("Изменить") : e.label)
              ).position(route.label).zIndex(2)
            }
          }
          ForEach(b.nodes) { n in
            if graphMode {
              graphNode(n).position(x: (n.x + n.width / 2) * zoom, y: (n.y + n.height / 2) * zoom)
                .zIndex(selected == n.id ? 1 : 0)
            } else {
              let origin = nodeOrigin(n)
              card(n).frame(width: n.width, height: n.height).scaleEffect(zoom, anchor: .topLeading)
                .frame(width: n.width * zoom, height: n.height * zoom, alignment: .topLeading)
                .offset(x: origin.x * zoom, y: origin.y * zoom).zIndex(selected == n.id ? 1 : 0)
            }
          }
          if b.nodes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
              Image(systemName: "square.dashed").font(.largeTitle).foregroundStyle(.secondary)
              Text(L("Чистое полотно")).font(.title2.weight(.semibold))
              Text(L("Добавь карточку, фото или существующую заметку.")).foregroundStyle(.secondary)
              Button(L("Первая карточка")) { newCard() }.buttonStyle(MomentumPrimaryStyle())
            }.padding(36)
          }
        }.frame(width: canvasWidth, height: canvasHeight).coordinateSpace(name: "researchBoard")
      }.defaultScrollAnchor(.topLeading, for: .initialOffset).background(
        momentumThemeColor("0A0B0D", "E9ECE7"))
    }
  }
  func nodeKind(_ n: ResearchNode) -> (String, String, Color) {
    if n.photo != nil { return (L("Референс"), "photo", accent) }
    if let id = n.entryId, let e = snapshot.entries.first(where: { $0.id == id }) {
      return (label(e.kind), glyph(e.kind), e.kind == "task" ? criticalAccent : .secondary)
    }
    return (L("Карточка"), "note.text", .secondary)
  }
  func graphNode(_ n: ResearchNode) -> some View {
    let kind = nodeKind(n)
    return Button {
      selectNode(n)
    } label: {
      ZStack(alignment: .top) {
        Circle().fill(kind.2).frame(width: 26 * zoom, height: 26 * zoom).overlay(
          Circle().stroke(multi.contains(n.id) ? accent : .clear, lineWidth: 2).padding(-5))
        VStack(spacing: 2) {
          Text(n.title).font(.system(size: max(10, 13 * zoom), weight: .medium)).lineLimit(2)
          Text(kind.0).font(.caption2).foregroundStyle(kind.2)
        }.padding(.vertical, 2).background(
          momentumThemeColor("0A0B0D", "E9ECE7").opacity(0.97),
          in: RoundedRectangle(cornerRadius: 4)
        ).offset(y: 26 * zoom + 8).frame(width: max(110, 170 * zoom))
      }.frame(width: 26 * zoom, height: 26 * zoom)
    }.buttonStyle(.plain).help(n.title)
  }
  func card(_ n: ResearchNode) -> some View {
    let kind = nodeKind(n)
    return VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 6) {
        Image(systemName: kind.1)
        Text(kind.0.uppercased()).font(.system(size: 9, weight: .semibold)).tracking(0.55)
        Spacer()
        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
      }.foregroundStyle(kind.2).padding(.horizontal, 12).padding(.top, 11).contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 4, coordinateSpace: .named("researchBoard")).onChanged { v in
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
              if dragID != n.id {
                selected = n.id
                selectedEdge = nil
                multi = [n.id]
                dragID = n.id
              }
              dragDelta = v.translation
            }
          }.onEnded { v in
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
              model.modify { b in
                if let i = b.nodes.firstIndex(where: { $0.id == n.id }) {
                  b.nodes[i].x = ResearchLayout.snap(
                    n.x + v.translation.width / zoom, enabled: snap)
                  b.nodes[i].y = ResearchLayout.snap(
                    n.y + v.translation.height / zoom, enabled: snap)
                }
              }
              dragID = nil
              dragDelta = .zero
            }
          })
      Text(n.title).font(.system(size: 14, weight: .semibold)).lineLimit(2).padding(.horizontal, 12)
      if let file = n.photo {
        ResearchPhoto(file: file, marks: n.annotations).frame(height: 142).background(
          .black.opacity(0.24), in: RoundedRectangle(cornerRadius: 4)
        ).padding(.horizontal, 9)
      }
      Text(n.body.isEmpty ? L("Нет описания") : n.body).font(.system(size: 12)).foregroundStyle(
        n.body.isEmpty ? .tertiary : .secondary
      ).lineLimit(n.photo == nil ? 4 : 3).frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.horizontal, 12)
      Spacer(minLength: 0)
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(
      momentumThemeColor("151719", "FFFFFF"), in: RoundedRectangle(cornerRadius: 8)
    ).overlay(
      RoundedRectangle(cornerRadius: 8).stroke(
        multi.contains(n.id) || linking == n.id ? accent : uiTone.opacity(0.12),
        lineWidth: multi.contains(n.id) ? 1.8 : 1)
    )
    .clipShape(RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle()).onTapGesture {
      selectNode(n)
    }.onTapGesture(count: 2) { editing = n }
    .contextMenu {
      Button(L("Изменить")) { editing = n }
      if n.photo != nil { Button(L("Разметить фото")) { annotating = n } }
      Button(L("Связать")) {
        selected = n.id
        selectedEdge = nil
        multi = [n.id]
        linking = n.id
      }
      if let id = n.entryId, let e = snapshot.entries.first(where: { $0.id == id }) {
        Button(L("Открыть исходную запись")) { openEntry(e) }
      }
      Divider()
      Button(L("Убрать карточку"), role: .destructive) { deleteNode = n }
    }
  }
  func zoomBar(_ b: ResearchBoard, viewport: CGSize) -> some View {
    HStack(spacing: 12) {
      Button {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.20)) {
          zoom = max(0.2, zoom - 0.1)
        }
      } label: {
        Image(systemName: "minus")
      }.buttonStyle(.plain)
      Text(String(Int(zoom * 100)) + "%").font(.caption.monospacedDigit()).frame(width: 44)
      Button {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.20)) {
          zoom = min(1.7, zoom + 0.1)
        }
      } label: {
        Image(systemName: "plus")
      }.buttonStyle(.plain)
      Divider().frame(height: 19)
      Button {
        let x = (b.nodes.map { $0.x + $0.width }.max() ?? 500) + 40
        let y = (b.nodes.map { $0.y + Double($0.height) }.max() ?? 400) + 40
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
          zoom = min(1.25, max(0.2, min(viewport.width / x, (viewport.height - 55) / y)))
        }
      } label: {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
      }.buttonStyle(.plain).help(L("Уместить полотно"))
    }.font(.system(size: 13)).padding(10).background(
      .regularMaterial, in: RoundedRectangle(cornerRadius: 9)
    ).overlay(RoundedRectangle(cornerRadius: 9).stroke(hairline))
  }
  func miniMap(_ b: ResearchBoard) -> some View {
    Canvas { ctx, size in
      let maxX = max(1000, (b.nodes.map { $0.x + $0.width }.max() ?? 0) + 180)
      let maxY = max(700, (b.nodes.map { $0.y + Double($0.height) }.max() ?? 0) + 180)
      let scale = min((size.width - 14) / maxX, (size.height - 14) / maxY)
      for n in b.nodes {
        let rect = CGRect(
          x: 7 + n.x * scale, y: 7 + n.y * scale, width: max(2, n.width * scale),
          height: max(2, n.height * scale))
        ctx.fill(
          Path(roundedRect: rect, cornerRadius: 1.5),
          with: .color(multi.contains(n.id) ? accent.opacity(0.75) : uiTone.opacity(0.22)))
      }
    }.frame(width: 120, height: 76).background(
      momentumThemeColor("121416", "F2F4EE"), in: RoundedRectangle(cornerRadius: 8)
    ).overlay(RoundedRectangle(cornerRadius: 8).stroke(hairline)).accessibilityLabel(
      L("Обзор полотна"))
  }
  func nodeBinding(_ id: String, _ kp: WritableKeyPath<ResearchNode, String>) -> Binding<String> {
    Binding(
      get: { model.board?.nodes.first { $0.id == id }?[keyPath: kp] ?? "" },
      set: { value in
        model.modify { b in
          if let i = b.nodes.firstIndex(where: { $0.id == id }) {
            b.nodes[i][keyPath: kp] = String(value.prefix(kp == \.title ? 120 : 12000))
          }
        }
      })
  }
  func edgeBinding(_ id: String, _ kp: WritableKeyPath<ResearchEdge, String?>, fallback: String)
    -> Binding<String>
  {
    Binding(
      get: { model.board?.edges.first { $0.id == id }?[keyPath: kp] ?? fallback },
      set: { value in
        model.modify { b in
          if let i = b.edges.firstIndex(where: { $0.id == id }) { b.edges[i][keyPath: kp] = value }
        }
      })
  }
  func edgeLabel(_ id: String) -> Binding<String> {
    Binding(
      get: { model.board?.edges.first { $0.id == id }?.label ?? "" },
      set: { value in
        model.modify { b in
          if let i = b.edges.firstIndex(where: { $0.id == id }) {
            b.edges[i].label = String(value.prefix(120))
          }
        }
      })
  }
  func edgeDash(_ id: String) -> Binding<Bool> {
    Binding(
      get: { model.board?.edges.first { $0.id == id }?.isDashed ?? false },
      set: { value in
        model.modify { b in
          if let i = b.edges.firstIndex(where: { $0.id == id }) { b.edges[i].dashed = value }
        }
      })
  }
  func inspector(_ b: ResearchBoard) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text(activeEdge != nil ? L("Связь") : L("Карточка")).font(
          .system(size: 13, weight: .semibold))
        Spacer()
        Button {
          withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.20)) { showInspector = false }
        } label: {
          Image(systemName: "sidebar.right")
        }.buttonStyle(.plain).foregroundStyle(.secondary).help(L("Скрыть инспектор"))
      }.padding(14)
      Line()
      ScrollView {
        if let edge = activeEdge {
          edgeInspector(edge, b)
        } else if let n = activeNode {
          nodeInspector(n, b)
        } else {
          VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "cursorarrow.rays").font(.title2).foregroundStyle(.secondary)
            Text(L("Выбери карточку или связь")).font(.headline)
            Text(L("Shift + клик — несколько карточек. Выравнивание доступно слева.")).font(
              .caption
            ).foregroundStyle(.secondary)
            if !b.nodes.isEmpty {
              Button(L("Ровная сетка")) { applyLayout("grid", b) }.buttonStyle(MomentumGlassStyle())
            }
          }.frame(maxWidth: .infinity, alignment: .leading).padding(15)
        }
      }.momentumScrollEdge().frame(maxHeight: .infinity)
    }.background(ink)
  }
  func nodeInspector(_ n: ResearchNode, _ b: ResearchBoard) -> some View {
    let kind = nodeKind(n)
    let connections = b.edges.filter { $0.source == n.id || $0.target == n.id }
    return VStack(alignment: .leading, spacing: 13) {
      if multi.count > 1 {
        Text(L("Выбранные карточки") + " · " + String(multi.count)).font(.caption.weight(.medium))
          .foregroundStyle(accent)
      }
      Label(kind.0, systemImage: kind.1).font(.caption).foregroundStyle(kind.2)
      TextField(L("Название"), text: nodeBinding(n.id, \.title)).font(
        .system(size: 17, weight: .semibold)
      ).textFieldStyle(.plain).padding(7).background(
        uiTone.opacity(0.04), in: RoundedRectangle(cornerRadius: 5))
      if let photo = n.photo {
        ResearchPhoto(file: photo, marks: n.annotations).frame(height: 133).background(
          uiTone.opacity(0.04), in: RoundedRectangle(cornerRadius: 5))
        Button {
          annotating = n
        } label: {
          Label(L("Разметка фото"), systemImage: "pencil.tip.crop.circle")
        }.buttonStyle(MomentumGlassStyle())
        HStack {
          Button(L("Отсоединить фото")) {
            model.modify { b in
              if let i = b.nodes.firstIndex(where: { $0.id == n.id }) {
                b.nodes[i].photo = nil
                b.nodes[i].photoName = nil
                b.nodes[i].annotations = []
              }
            }
          }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
          Spacer()
        }
      } else {
        Button {
          Task {
            if let file = await model.importPhoto() {
              model.modify { b in
                if let i = b.nodes.firstIndex(where: { $0.id == n.id }) {
                  b.nodes[i].photo = file.attachment
                  b.nodes[i].photoName = file.attachmentName
                  b.nodes[i].annotations = []
                }
              }
            }
          }
        } label: {
          Label(L("Добавить фото"), systemImage: "photo.badge.plus")
        }.buttonStyle(MomentumGlassStyle())
      }
      Text(L("Описание")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
      TextEditor(text: nodeBinding(n.id, \.body)).font(.system(size: 12)).scrollContentBackground(
        .hidden
      ).frame(minHeight: 110, maxHeight: 170).padding(5).background(
        uiTone.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
      Line()
      Text(L("Связи") + " · " + String(connections.count)).font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
      ForEach(connections) { e in
        let other = b.nodes.first { $0.id == (e.source == n.id ? e.target : e.source) }
        Button {
          selectEdge(e)
        } label: {
          HStack(spacing: 8) {
            Image(systemName: e.source == n.id ? "arrow.up.right" : "arrow.down.left")
              .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
              Text(other?.title ?? L("Связь")).lineLimit(1)
              if !e.label.isEmpty {
                Text(e.label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
              }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
          }.font(.system(size: 12)).padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
      Button {
        linking = linking == n.id ? nil : n.id
      } label: {
        Label(linking == n.id ? L("Отмена связи") : L("Добавить связь"), systemImage: "plus")
      }.buttonStyle(MomentumGlassStyle())
      if let id = n.entryId, let e = snapshot.entries.first(where: { $0.id == id }) {
        Button {
          openEntry(e)
        } label: {
          Label(L("Открыть исходную запись"), systemImage: "arrow.up.forward.app")
        }.buttonStyle(.plain).foregroundStyle(accent).font(.caption)
      }
      Line()
      Button(role: .destructive) {
        deleteNode = n
      } label: {
        Label(L("Убрать карточку"), systemImage: "trash")
      }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).padding(.vertical, 5)
    }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
  }
  func edgeInspector(_ e: ResearchEdge, _ b: ResearchBoard) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 6) {
        Text(b.nodes.first { $0.id == e.source }?.title ?? "—").lineLimit(2)
        Image(
          systemName: e.resolvedDirection == "both"
            ? "arrow.left.and.right" : e.resolvedDirection == "none" ? "minus" : "arrow.right"
        ).foregroundStyle(accent)
        Text(b.nodes.first { $0.id == e.target }?.title ?? "—").lineLimit(2)
      }.font(.system(size: 13, weight: .medium))
      Line()
      Text(L("Подпись стрелки")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
      TextField(L("Подпись стрелки"), text: edgeLabel(e.id)).textFieldStyle(.roundedBorder)
      Text(L("Форма")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
      MomentumTabs(
        selection: edgeBinding(e.id, \.style, fallback: "straight"),
        items: researchStyles.map { ($0.0, L($0.1)) }, compact: true)
      Text(L("Направление")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
      MomentumDropdown(
        title: L("Направление"), selection: edgeBinding(e.id, \.direction, fallback: "forward"),
        items: researchDirections.map { ($0.0, L($0.1)) })
      Toggle(L("Пунктир"), isOn: edgeDash(e.id)).toggleStyle(.switch)
      Line()
      Button {
        if let source = b.nodes.first(where: { $0.id == e.source }) { selectNode(source) }
      } label: {
        Label(L("Открыть исходную карточку"), systemImage: "arrow.up.left")
      }.buttonStyle(MomentumGlassStyle())
      Button {
        if let target = b.nodes.first(where: { $0.id == e.target }) { selectNode(target) }
      } label: {
        Label(L("Открыть целевую карточку"), systemImage: "arrow.down.right")
      }.buttonStyle(MomentumGlassStyle())
      Button(role: .destructive) {
        model.modify { $0.edges.removeAll { $0.id == e.id } }
        selectedEdge = nil
      } label: {
        Label(L("Убрать связь"), systemImage: "trash")
      }.buttonStyle(.plain).foregroundStyle(.red.opacity(0.8)).font(.caption).padding(.vertical, 5)
    }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
  }
  func nameSheet(title: String, save: @escaping () -> Void) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      MomentumModalHeader(
        title: title,
        close: {
          newBoard = false
          rename = false
        })
      TextField(L("Название"), text: $boardName).textFieldStyle(.roundedBorder)
      HStack {
        Spacer()
        Button(L("Отмена")) {
          newBoard = false
          rename = false
        }.buttonStyle(MomentumGlassStyle())
        Button(L("Сохранить")) {
          newBoard = false
          rename = false
          save()
        }.buttonStyle(MomentumPrimaryStyle()).disabled(
          boardName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }.padding(28).frame(width: 450)
  }
  var entrySheet: some View {
    VStack(alignment: .leading, spacing: 12) {
      MomentumModalHeader(title: L("Привязать запись"), close: { pickEntry = false })
      TextField(L("Поиск"), text: $query).textFieldStyle(.roundedBorder)
      List(
        snapshot.entries.filter {
          query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
        }
      ) { e in
        Button {
          guard var n = initialNode() else { return }
          n.title = e.title
          n.body = e.body
          n.entryId = e.id
          if let a = e.attachments?.first(where: {
            $0.isPhoto && ["png", "jpg", "jpeg", "webp"].contains($0.fileExtension)
          }) {
            n.photo = a.attachment
            n.photoName = a.attachmentName
          }
          saveNode(n)
          pickEntry = false
        } label: {
          VStack(alignment: .leading) {
            Label(e.title, systemImage: glyph(e.kind))
            Text(label(e.kind)).font(.caption).foregroundStyle(.secondary)
          }
        }.buttonStyle(.plain)
      }
      HStack {
        Spacer()
        Button(L("Отмена")) { pickEntry = false }.buttonStyle(MomentumGlassStyle())
      }
    }.padding(20).frame(width: 530, height: 480)
  }
}
struct ResearchCardEditor: View {
  @State var node: ResearchNode
  let apply: (ResearchNode) -> Void
  let upload: () async -> ResearchFile?
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      MomentumModalHeader(title: L("Карточка"), close: { dismiss() })
      TextField(L("Название"), text: $node.title).textFieldStyle(.roundedBorder)
      TextEditor(text: $node.body).scrollContentBackground(.hidden).frame(minHeight: 120).padding(8)
        .background(uiTone.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
      if let file = node.photo {
        ResearchPhoto(file: file, marks: node.annotations).frame(height: 165)
        HStack {
          Text(node.photoName ?? L("Фото")).font(.caption).lineLimit(1)
          Spacer()
          Button(L("Отсоединить фото")) {
            node.photo = nil
            node.photoName = nil
            node.annotations = []
          }
        }
      }
      Button {
        Task {
          if let f = await upload() {
            node.photo = f.attachment
            node.photoName = f.attachmentName
            node.annotations = []
          }
        }
      } label: {
        Label(L("Добавить фото"), systemImage: "photo.badge.plus")
      }.buttonStyle(MomentumGlassStyle())
      HStack {
        Spacer()
        Button(L("Отмена")) { dismiss() }.buttonStyle(MomentumGlassStyle())
        Button(L("Сохранить")) {
          if node.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            node.title = L("Карточка")
          }
          node.title = String(node.title.prefix(120))
          node.body = String(node.body.prefix(12000))
          apply(node)
          dismiss()
        }.buttonStyle(MomentumPrimaryStyle())
      }
    }.padding(28).frame(width: 500)
  }
}

// A single fixed-tone, viewport-filling work surface. Grid pixels stay quiet
// at all zoom levels and never expose the app wallpaper.
struct ResearchCanvasSurface: View {
  let zoom: Double
  let gridVisible: Bool
  var body: some View {
    ZStack {
      momentumThemeColor("0A0B0D", "E9ECE7")
      if gridVisible {
        Canvas { ctx, size in
          let step = max(18, 28 * zoom, max(size.width, size.height) / 340)
          var dots = Path()
          for y in stride(from: step / 2, through: size.height, by: step) {
            for x in stride(from: step / 2, through: size.width, by: step) {
              dots.addEllipse(in: CGRect(x: x, y: y, width: 1.2, height: 1.2))
            }
          }
          ctx.fill(dots, with: .color(uiTone.opacity(0.15)))
        }.allowsHitTesting(false)
      }
    }
  }
}

// Keep the empty board's explanation and its single action together.
struct CanvasEmptyState: View {
  var error: String?
  let create: () -> Void
  var body: some View {
    VStack(spacing: 13) {
      Image(systemName: "point.3.connected.trianglepath.dotted").font(
        .system(size: 36, weight: .light)
      ).foregroundStyle(accent)
      Text(L("Начни с чистого полотна")).font(.system(size: 22, weight: .semibold)).tracking(-0.3)
      Text(L("Создавай карточки, прикрепляй фотографии и связывай мысли стрелками.")).font(
        .subheadline
      ).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 310)
      Button(action: create) { Label(L("Новое полотно"), systemImage: "plus") }.buttonStyle(
        MomentumPrimaryStyle()
      ).padding(.top, 5)
      if let error { Text(error).foregroundStyle(.orange).font(.caption) }
    }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
