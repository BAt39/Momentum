import AppKit
import SwiftUI

// The map represents real task completions, not elapsed calendar days.
struct TerritoryCell: Hashable {
  let x: Int
  let y: Int
  var neighbors: [TerritoryCell] {
    [.init(x: x + 1, y: y), .init(x: x, y: y - 1), .init(x: x - 1, y: y), .init(x: x, y: y + 1)]
  }
}
enum TerritoryAtlas {
  static let width = 27, height = 19
  // Hand-shaped coastline: northern horns, a sheltered eastern bay, and
  // a long southern peninsula. The capacity and per-task accounting stay
  // identical to the previous atlas. Each cell has exactly one owner.
  static let rows: [[ClosedRange<Int>]] = [
    [], [16...20], [8...10, 15...20], [7...11, 14...20], [5...12, 13...21],
    [4...22], [3...25], [3...24], [2...19, 21...24], [1...18, 22...24],
    [1...17, 22...25], [2...17, 20...24], [4...23], [5...20], [7...18],
    [8...17], [9...15], [11...15], [13...14],
  ]
  static let land: Set<TerritoryCell> = Set(
    rows.enumerated().flatMap { y, rs in rs.flatMap { r in r.map { TerritoryCell(x: $0, y: y) } } })
  static var names: [String] {
    [
      L("Западные земли"), L("Северное плато"), L("Центральная область"), L("Южный край"),
      L("Восточные земли"),
    ]
  }
  static let seeds = [
    TerritoryCell(x: 5, y: 9), .init(x: 13, y: 4), .init(x: 13, y: 9), .init(x: 13, y: 15),
    .init(x: 22, y: 10),
  ]
  static func region(_ c: TerritoryCell) -> Int {
    seeds.indices.min { a, b in
      let da = abs(c.x - seeds[a].x) + abs(c.y - seeds[a].y)
      let db = abs(c.x - seeds[b].x) + abs(c.y - seeds[b].y)
      return da == db ? a < b : da < db
    } ?? 0
  }
  static let order: [TerritoryCell] = {
    let origin = TerritoryCell(x: 2, y: 9)
    var reached: Set<TerritoryCell> = [origin]
    var out = [origin]
    var frontier = Set(origin.neighbors.filter { land.contains($0) })
    while let cell = frontier.min(by: { a, b in
      let ra = region(a)
      let rb = region(b)
      if ra != rb { return ra < rb }
      let da = abs(a.x - seeds[ra].x) + abs(a.y - seeds[ra].y)
      let db = abs(b.x - seeds[rb].x) + abs(b.y - seeds[rb].y)
      if da != db { return da < db }
      return a.y == b.y ? a.x < b.x : a.y < b.y
    }) {
      frontier.remove(cell)
      reached.insert(cell)
      out.append(cell)
      for n in cell.neighbors where land.contains(n) && !reached.contains(n) { frontier.insert(n) }
    }
    return out
  }()
  static let indexes = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
  static let capacity = order.count
  static let regionSizes = names.indices.map { i in land.filter { region($0) == i }.count }
  static func entries(_ s: Snapshot) -> [Entry] {
    s.entries.filter { $0.kind == "task" && $0.done }.sorted {
      let a = $0.completed ?? ""
      let b = $1.completed ?? ""
      return a == b ? $0.id < $1.id : a < b
    }
  }
  static func currentPage(_ n: Int) -> Int { max(0, n / max(1, capacity)) }
  static func filled(_ count: Int, page: Int) -> Int {
    max(0, min(capacity, count - page * capacity))
  }
}

// A restrained, monochromatic cartographic palette. Region edges carry the
// geography; the only warm accent is the next territory to be unlocked.
enum TerritoryPalette {
  static let ocean = momentumThemeColor("0C0D10", "E9ECE7")
  static let land = momentumThemeColor("292B30", "C9D0C8")
  static let captured = momentumThemeColor("A9C3AF", "629578")
  static let latest = momentumThemeColor("D4E5D3", "2B7250")
  static let target = momentumThemeColor("BDCCBE", "578067")
  static let coast = momentumThemeColor("55595D", "9CA99E")
  static let region = momentumThemeColor("707479", "8E9A91")
  static let selected = uiTone
  static let unclaimed = zip(
    ["2B2D31", "303237", "27292E", "2D3034", "303236"],
    ["D0D6CD", "C5CEC2", "D7DDD3", "CCD4C9", "C8D1C6"]
  ).map { momentumThemeColor($0.0, $0.1) }
  static let mapStroke = uiTone.opacity(0.08)
  static let muted = momentumThemeColor("81868B", "5C6B61")
}
struct TerritoryMap: View {
  let filled: Int
  var compact = false
  var selected: TerritoryCell? = nil
  var choose: ((TerritoryCell) -> Void)? = nil
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var earnedPulse = 0.0
  var body: some View {
    GeometryReader { g in
      let unit = min(
        g.size.width / CGFloat(TerritoryAtlas.width), g.size.height / CGFloat(TerritoryAtlas.height)
      )
      let ox = (g.size.width - unit * CGFloat(TerritoryAtlas.width)) / 2
      let oy = (g.size.height - unit * CGFloat(TerritoryAtlas.height)) / 2
      let count = max(0, min(TerritoryAtlas.capacity, filled))
      Canvas { ctx, size in
        guard unit > 0 else { return }
        func rect(_ c: TerritoryCell) -> CGRect {
          CGRect(
            x: ox + CGFloat(c.x) * unit, y: oy + CGFloat(c.y) * unit, width: unit, height: unit)
        }
        let gap = min(compact ? 0.75 : 1.35, max(0.45, unit * 0.07))
        // Solid square territory units, without decorative graticule or faux terrain.
        for c in TerritoryAtlas.order {
          let i = TerritoryAtlas.indexes[c]!
          let r = rect(c)
          let color: Color =
            i < count
            ? (i == count - 1 ? TerritoryPalette.latest : TerritoryPalette.captured)
            : TerritoryPalette.unclaimed[TerritoryAtlas.region(c)]
          let tile = r.insetBy(dx: gap, dy: gap)
          ctx.fill(
            Path(roundedRect: tile, cornerRadius: min(1.7, unit * 0.075)), with: .color(color))
        }
        // Coastlines and region borders are drawn once, after the cells.
        // This keeps borders crisp and avoids double strokes at shared edges.
        var coastline = Path()
        var regions = Path()
        for c in TerritoryAtlas.order {
          let r = rect(c)
          let edges = [
            (CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY)),
            (CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY)),
            (CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.minX, y: r.maxY)),
            (CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)),
          ]
          for (edge, n) in c.neighbors.enumerated() {
            let coastal = !TerritoryAtlas.land.contains(n)
            let boundary =
              !coastal && (edge == 0 || edge == 3)
              && TerritoryAtlas.region(n) != TerritoryAtlas.region(c)
            if coastal {
              coastline.move(to: edges[edge].0)
              coastline.addLine(to: edges[edge].1)
            } else if boundary {
              regions.move(to: edges[edge].0)
              regions.addLine(to: edges[edge].1)
            }
          }
        }
        ctx.stroke(
          regions, with: .color(TerritoryPalette.region.opacity(0.47)),
          style: StrokeStyle(lineWidth: compact ? 0.45 : 0.7, dash: [2, 3]))
        ctx.stroke(
          coastline, with: .color(TerritoryPalette.coast.opacity(0.7)),
          lineWidth: compact ? 0.45 : 0.8)
        if count < TerritoryAtlas.capacity {
          let r = rect(TerritoryAtlas.order[count]).insetBy(dx: gap + 0.45, dy: gap + 0.45)
          ctx.stroke(
            Path(r), with: .color(TerritoryPalette.target.opacity(0.75)),
            style: StrokeStyle(lineWidth: compact ? 0.75 : 1.2, dash: compact ? [] : [2, 2]))
          if !compact && unit > 13 {
            ctx.fill(
              Path(ellipseIn: CGRect(x: r.midX - 1.6, y: r.midY - 1.6, width: 3.2, height: 3.2)),
              with: .color(TerritoryPalette.target.opacity(0.6)))
          }
        }
        if count > 0 && earnedPulse > 0 && !reduceMotion {
          let r = rect(TerritoryAtlas.order[count - 1]).insetBy(
            dx: -unit * CGFloat(0.5 * (1 - earnedPulse)),
            dy: -unit * CGFloat(0.5 * (1 - earnedPulse)))
          ctx.stroke(
            Path(r), with: .color(TerritoryPalette.latest.opacity(earnedPulse * 0.78)),
            lineWidth: compact ? 1 : 1.6)
        }
        if let selected, TerritoryAtlas.land.contains(selected) {
          let r = rect(selected).insetBy(dx: gap + 0.8, dy: gap + 0.8)
          ctx.stroke(Path(r), with: .color(TerritoryPalette.selected), lineWidth: compact ? 1 : 1.5)
        }
      }.contentShape(Rectangle())
        .gesture(
          SpatialTapGesture().onEnded { v in
            guard unit > 0 else { return }
            let c = TerritoryCell(
              x: Int(floor((v.location.x - ox) / unit)), y: Int(floor((v.location.y - oy) / unit)))
            if TerritoryAtlas.land.contains(c) { choose?(c) }
          })
    }
    .aspectRatio(CGFloat(TerritoryAtlas.width) / CGFloat(TerritoryAtlas.height), contentMode: .fit)
    .onChange(of: filled) { old, new in
      guard new > old, !reduceMotion else { return }
      earnedPulse = 1
      withAnimation(.easeOut(duration: 0.85)) { earnedPulse = 0 }
    }
    .accessibilityLabel(
      LT("Территория: {0} из {1} клеток", ["\(filled)", "\(TerritoryAtlas.capacity)"]))
  }
}
struct TerritoryMeter: View {
  let value: Int
  let total: Int
  var body: some View {
    GeometryReader { g in
      let ratio = max(0, min(1, CGFloat(value) / CGFloat(max(1, total))))
      ZStack(alignment: .leading) {
        Capsule().fill(uiTone.opacity(0.08))
        Capsule().fill(TerritoryPalette.captured).frame(width: g.size.width * ratio)
      }
    }.frame(height: 4).accessibilityLabel("\(value) / \(total)")
  }
}
struct TerritoryMini: View {
  let s: Snapshot
  var n: Int { TerritoryAtlas.entries(s).count }
  var page: Int { TerritoryAtlas.currentPage(n) }
  var count: Int { TerritoryAtlas.filled(n, page: page) }
  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      TerritoryMap(filled: count, compact: true).padding(8).background(
        TerritoryPalette.ocean, in: RoundedRectangle(cornerRadius: 10)
      ).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(TerritoryPalette.mapStroke))
      HStack {
        Text(LT("{0} клеток", ["\(n)"])).font(.subheadline.weight(.semibold)).monospacedDigit()
        Spacer()
        Text(LT("Сегодня +{0}", ["\(s.stats.done)"])).font(.caption.weight(.medium))
          .foregroundStyle(TerritoryPalette.captured)
      }
      TerritoryMeter(value: count, total: TerritoryAtlas.capacity)
    }
  }
}
struct ProgressScreen: View {
  @ObservedObject var store: Store
  let s: Snapshot
  @State private var page = 0
  @State private var selection: TerritoryCell?
  @State private var selectedDay = Date()
  @State private var historyMonth = Date()
  @State private var goal = 5
  var all: [Entry] { TerritoryAtlas.entries(s) }
  var currentPage: Int { TerritoryAtlas.currentPage(all.count) }
  var filled: Int { TerritoryAtlas.filled(all.count, page: page) }
  var completed: [Entry] {
    all.filter { String($0.completed?.prefix(10) ?? "") == dayString(selectedDay) }
  }
  var counts: [String: Int] {
    Dictionary(grouping: all) { String(($0.completed ?? "").prefix(10)) }.mapValues(\.count)
  }
  var selectedCell: TerritoryCell? {
    selection
      ?? (filled < TerritoryAtlas.capacity
        ? TerritoryAtlas.order[filled] : TerritoryAtlas.order.last)
  }
  var selectedIndex: Int? { selectedCell.flatMap { TerritoryAtlas.indexes[$0] } }
  var selectedEntry: Entry? {
    guard let i = selectedIndex, i < filled else { return nil }
    let k = page * TerritoryAtlas.capacity + i
    return all.indices.contains(k) ? all[k] : nil
  }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 25) {
        Heading(title: L("Территория"), subtitle: L("Одна выполненная задача — одна новая клетка."))
        VStack(alignment: .leading, spacing: 16) {
          HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
              Text(
                (momentumIsEnglish() ? "TERRITORY " : "ТЕРРИТОРИЯ ")
                  + String(format: "%02d", page + 1)
              ).font(.system(size: 11, weight: .medium)).tracking(1.3).foregroundStyle(.secondary)
              HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("\(filled)").font(.system(size: 44, weight: .medium, design: .default))
                  .monospacedDigit()
                Text("/ \(TerritoryAtlas.capacity)").font(.title3).foregroundStyle(.secondary)
              }
              Text(LT("{0} всего · +{1} сегодня", ["\(all.count)", "\(s.stats.done)"])).font(
                .caption
              ).foregroundStyle(TerritoryPalette.captured)
            }
            Spacer()
            HStack(spacing: 8) {
              Button {
                page -= 1
                selection = nil
              } label: {
                Image(systemName: "chevron.left").frame(width: 24, height: 24)
              }.disabled(page == 0)
              Text("\(page+1) / \(currentPage+1)").font(.caption.monospacedDigit())
              Button {
                page += 1
                selection = nil
              } label: {
                Image(systemName: "chevron.right").frame(width: 24, height: 24)
              }.disabled(page >= currentPage)
            }.buttonStyle(MomentumGlassStyle())
          }
          TerritoryMap(filled: filled, selected: selection, choose: { selection = $0 })
            .padding(12).background(TerritoryPalette.ocean, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(TerritoryPalette.mapStroke))
          HStack(spacing: 15) {
            legend(TerritoryPalette.captured, L("Завоёвано"))
            legend(TerritoryPalette.land, L("Не открыто"))
            legend(TerritoryPalette.target, L("Следующая клетка"), outlined: true)
            Spacer()
            Text("\(Int(Double(filled)*100/Double(TerritoryAtlas.capacity)))%").font(
              .caption.monospacedDigit()
            ).foregroundStyle(.secondary)
          }
          Divider()
          HStack(alignment: .top, spacing: 12) {
            Image(systemName: selectedEntry != nil ? "checkmark.seal.fill" : "flag")
              .foregroundStyle(
                selectedEntry != nil ? TerritoryPalette.captured : TerritoryPalette.target
              ).font(.title3)
            VStack(alignment: .leading, spacing: 5) {
              if let c = selectedCell {
                Text(
                  TerritoryAtlas.names[TerritoryAtlas.region(c)]
                    + LT(" · клетка {0}", ["\((selectedIndex ?? 0)+1)"])
                ).font(.caption).foregroundStyle(.secondary)
              }
              Text(
                selectedEntry?.title
                  ?? (selectedIndex == filled ? L("Следующая цель") : L("Не завоёвано"))
              ).font(.headline)
              Text(
                selectedEntry.map { String(($0.completed ?? "").prefix(10)) }
                  ?? L("Заверши задание, чтобы расширить территорию.")
              ).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
          }
        }.padding(24).background(surface.opacity(0.72), in: RoundedRectangle(cornerRadius: 13))
          .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(hairline))
        VStack(alignment: .leading, spacing: 12) {
          Text(L("Области")).font(.title3.weight(.semibold))
          ForEach(TerritoryAtlas.names.indices, id: \.self) { i in
            let cap = TerritoryAtlas.regionSizes[i]
            let done = TerritoryAtlas.order.prefix(filled).filter { TerritoryAtlas.region($0) == i }
              .count
            HStack(spacing: 12) {
              Text(String(format: "%02d", i + 1)).font(.system(size: 10, design: .monospaced))
                .foregroundStyle(TerritoryPalette.muted).frame(width: 20)
              Text(TerritoryAtlas.names[i]).font(.subheadline)
              Spacer()
              TerritoryMeter(value: done, total: cap).frame(width: 105)
              Text("\(done)/\(cap)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 55, alignment: .trailing)
            }
          }
        }.padding(19).background(uiTone.opacity(0.035), in: RoundedRectangle(cornerRadius: 15))
        VStack(alignment: .leading, spacing: 16) {
          HStack {
            VStack(alignment: .leading, spacing: 3) {
              Text(momentumIsEnglish() ? "Activity" : "Активность").font(.title3.weight(.semibold))
              Text(momentumIsEnglish() ? "Completed tasks by day" : "Выполненные задачи по дням")
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
              moveHistoryMonth(-1)
            } label: {
              Image(systemName: "chevron.left").frame(width: 17)
            }
            .buttonStyle(MomentumGlassStyle())
            Text(MomentumMonth.text(historyMonth, "LLLL yyyy").capitalized).font(
              .system(size: 13, weight: .medium)
            ).lineLimit(1)
            Button {
              moveHistoryMonth(1)
            } label: {
              Image(systemName: "chevron.right").frame(width: 17)
            }
            .buttonStyle(MomentumGlassStyle()).disabled(
              MomentumMonth.sameMonth(historyMonth, parseDay(s.today)))
          }
          LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5
          ) {
            ForEach(0..<7, id: \.self) { i in
              Text(
                (momentumIsEnglish()
                  ? ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]
                  : ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"])[i]
              ).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).frame(
                maxWidth: .infinity
              ).padding(.bottom, 5)
            }
            ForEach(MomentumMonth.days(historyMonth), id: \.self) { d in historyCell(d) }
          }
          Divider()
          HStack {
            VStack(alignment: .leading, spacing: 4) {
              Text(MomentumMonth.text(selectedDay, "d MMMM").capitalized).font(.headline)
              Text(LT("{0} выполнено", ["\(completed.count)"])).font(.caption).foregroundStyle(
                .secondary)
            }
            Spacer()
            Text(L("Дневная цель")).font(.caption).foregroundStyle(.secondary)
            Stepper("\(goal)", value: $goal, in: 1...100).fixedSize()
            Button(L("Сохранить")) {
              Task { _ = await store.mutate("preferences", "POST", ["progress_goal": goal]) }
            }.buttonStyle(MomentumGlassStyle()).controlSize(.small)
          }
          TerritoryMeter(value: completed.count, total: goal)
          if completed.isEmpty {
            Text(
              momentumIsEnglish()
                ? "No completed tasks on this day." : "В этот день нет выполненных задач."
            ).font(.caption).foregroundStyle(.secondary).padding(.vertical, 4)
          }
          ForEach(completed) { e in
            HStack(spacing: 8) {
              Image(systemName: "checkmark").foregroundStyle(TerritoryPalette.captured).font(
                .caption)
              Text(e.title)
              Spacer()
              Text(String(e.completed?.dropFirst(11).prefix(5) ?? "")).font(
                .caption.monospacedDigit()
              ).foregroundStyle(.secondary)
            }
          }
        }.padding(19).background(uiTone.opacity(0.025), in: RoundedRectangle(cornerRadius: 12))
          .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(hairline))
      }.padding(31).frame(maxWidth: 900, alignment: .leading)
    }.momentumScrollEdge()
      .onAppear {
        page = currentPage
        selectedDay = parseDay(s.today)
        historyMonth = MomentumMonth.monthStart(selectedDay)
        goal = max(1, min(100, s.progressGoal ?? 5))
      }
      .onChange(of: all.count) { old, new in
        if page == TerritoryAtlas.currentPage(old) { page = TerritoryAtlas.currentPage(new) }
        selection = nil
      }
  }
  func moveHistoryMonth(_ delta: Int) {
    let next = MomentumMonth.monthStart(MomentumMonth.addingMonth(delta, to: historyMonth))
    guard next <= MomentumMonth.monthStart(parseDay(s.today)) else { return }
    historyMonth = next
    selectedDay = MomentumMonth.sameMonth(next, parseDay(s.today)) ? parseDay(s.today) : next
  }
  func historyCell(_ d: Date) -> some View {
    let key = MomentumMonth.key(d)
    let n = counts[key] ?? 0
    let active = key == MomentumMonth.key(selectedDay)
    let future = key > s.today
    let same = MomentumMonth.sameMonth(d, historyMonth)
    let today = key == s.today
    return Button {
      selectedDay = d
      if !same { historyMonth = MomentumMonth.monthStart(d) }
    } label: {
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Text(MomentumMonth.text(d, "d")).font(
            .system(size: 13, weight: active || today ? .semibold : .regular))
          Spacer(minLength: 2)
          if n > 0 {
            Text("\(n)").font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(
              accent)
          }
        }
        Capsule().fill(n > 0 ? accent : uiTone.opacity(0.055)).frame(height: 2).opacity(
          future ? 0 : 1)
      }.padding(.horizontal, 8).padding(.vertical, 8).frame(
        maxWidth: .infinity, minHeight: 42, alignment: .leading
      )
      .foregroundStyle(
        !same || future ? Color.secondary.opacity(0.50) : today ? accent : Color.primary
      )
      .background(
        active ? uiTone.opacity(0.055) : uiTone.opacity(0.018),
        in: RoundedRectangle(cornerRadius: 6)
      )
      .overlay(alignment: .bottom) {
        Rectangle().fill(active ? accent : .clear).frame(height: 2).padding(.horizontal, 5)
      }
      .animation(.easeInOut(duration: 0.18), value: active)
      .contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(future).help(
      MomentumMonth.text(d, "EEEE, d MMMM") + ": " + String(n) + L(" выполнено"))
  }
  func legend(_ color: Color, _ title: String, outlined: Bool = false) -> some View {
    HStack(spacing: 5) {
      ZStack {
        Rectangle().fill(outlined ? color.opacity(0.10) : color)
        if outlined { Rectangle().strokeBorder(color, lineWidth: 1) }
      }.frame(width: 10, height: 10)
      Text(title).font(.caption2).foregroundStyle(.secondary)
    }
  }
  func levelColor(_ n: Int) -> Color {
    switch n {
    case 0: return Color(hex: "25272B")
    case 1: return Color(hex: "414448")
    case 2: return Color(hex: "65686A")
    case 3: return Color(hex: "8C8F8B")
    default: return TerritoryPalette.captured
    }
  }
}
