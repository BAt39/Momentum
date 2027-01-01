import AVKit
import AppKit
import Charts
import CryptoKit
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

struct RecapPoint: Codable, Identifiable {
  let hour: Int
  let count: Int
  var id: Int { hour }
}
struct RecapTask: Codable, Identifiable {
  let id: String
  let title: String
  let project: String
  let completed: String
}
struct RecapProject: Codable, Identifiable {
  let id: String
  let name: String
  let color: String
  let count: Int
}
struct DailyReport: Codable {
  let date: String
  let today: String
  let headline: String
  let message: String
  let quote: String
  let done: Int
  let planned: Int
  let plannedDone: Int
  let focusSeconds: Int
  let sessionCount: Int
  let captured: Int
  let ideas: Int
  let notes: Int
  let remaining: Int
  let completed: [RecapTask]
  let projectTotals: [RecapProject]
  let history: [DayStat]
  let timeline: [RecapPoint]
  let clips: [Clip]
  var activeClipId: String? = nil
  var rewardUnlocked: Bool { done > 0 }
  var ratio: Double { planned > 0 ? Double(plannedDone) / Double(planned) : 0 }
  var percent: String { planned > 0 ? "\(Int((ratio*100).rounded()))%" : "—" }
}
// A stable, semantic revision. Telegram health, sorting, unrelated edits and polling
// do not create an unread report. All actual report inputs are represented.
enum RecapRevision {
  static func stamp(_ s: Snapshot, day: String, includeClips: Bool = false) -> String {
    let tasks = s.entries.filter { $0.kind == "task" && String($0.created.prefix(10)) <= day }
    let completed = tasks.filter { String(($0.completed ?? "").prefix(10)) == day }.sorted {
      $0.id < $1.id
    }
    let planned = tasks.filter { e in
      guard let due = e.due, due <= day else { return false }
      return e.completed == nil || String((e.completed ?? "").prefix(10)) >= day
    }
    let captures = s.entries.filter { String($0.created.prefix(10)) == day }
    let selectedProjects = Set(completed.compactMap(\.project))
    let projects = s.projects.filter { selectedProjects.contains($0.id) }.sorted { $0.id < $1.id }
    var history: [[String]] = []
    for i in 0..<7 {
      let d = dayString(
        Calendar.current.date(byAdding: .day, value: -i, to: parseDay(day)) ?? parseDay(day))
      let count = s.entries.filter {
        $0.kind == "task" && String(($0.completed ?? "").prefix(10)) == d
      }.count
      let sessions = s.sessions.filter { String($0.finished.prefix(10)) == d }
      history.append([
        d, String(count), String(sessions.reduce(0) { $0 + $1.seconds }),
        i == 0 ? String(sessions.count) : "",
      ])
    }
    var rows: [[String]] = [
      [
        day, String(planned.count),
        String(planned.filter { String(($0.completed ?? "").prefix(10)) == day }.count),
        String(captures.count), String(captures.filter { $0.kind == "idea" }.count),
        String(captures.filter { $0.kind == "note" }.count),
      ]
    ]
    rows += completed.map { [$0.id, $0.title, $0.project ?? "", $0.completed ?? ""] }
    rows += projects.map { [$0.id, $0.name, $0.color] }
    rows += history
    if includeClips {
      rows += s.media.filter { $0.theme == "recap" }.map { [$0.id, $0.path, $0.name] }
    }
    let data = (try? JSONEncoder().encode(rows)) ?? Data()
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
  static func unread(current: String, seen: String) -> Bool {
    !current.isEmpty && !seen.isEmpty && current != seen
  }
}
let reportGreen = Color(red: 0.68, green: 0.87, blue: 0.69)
struct RecapLine: View {
  let points: [RecapPoint]
  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width
      let h = geo.size.height
      let maxValue = max(1, points.map(\.count).max() ?? 1)
      let p = points.map {
        CGPoint(
          x: CGFloat($0.hour) / 24 * w, y: h - 6 - CGFloat($0.count) / CGFloat(maxValue) * (h - 20))
      }
      ZStack {
        Path { path in
          for i in 0...3 {
            let y = CGFloat(i) * h / 3
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: w, y: y))
          }
          for i in 0...4 {
            let x = CGFloat(i) * w / 4
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: h))
          }
        }.stroke(.white.opacity(0.06), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
        if let first = p.first, let last = p.last {
          Path { path in
            path.move(to: CGPoint(x: first.x, y: h))
            path.addLine(to: first)
            for i in 1..<p.count {
              path.addLine(to: CGPoint(x: p[i].x, y: p[i - 1].y))
              path.addLine(to: p[i])
            }
            path.addLine(to: CGPoint(x: last.x, y: h))
            path.closeSubpath()
          }.fill(
            LinearGradient(
              colors: [reportGreen.opacity(0.21), reportGreen.opacity(0.015)], startPoint: .top,
              endPoint: .bottom))
          Path { path in
            path.move(to: first)
            for i in 1..<p.count {
              path.addLine(to: CGPoint(x: p[i].x, y: p[i - 1].y))
              path.addLine(to: p[i])
            }
          }.stroke(reportGreen, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
          Circle().fill(reportGreen).frame(width: 6, height: 6).position(last)
        }
      }
    }
  }
}
final class RecapVideoView: NSView {
  override func makeBackingLayer() -> CALayer { AVPlayerLayer() }
  var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    videoLayer.videoGravity = .resizeAspectFill
  }
  required init?(coder: NSCoder) {
    super.init(coder: coder)
    wantsLayer = true
    videoLayer.videoGravity = .resizeAspectFill
  }
}
// Two synchronized playback layers. On a reroll the previous picture remains
// in place until the replacement AVPlayerLayer really has a decoded frame.
final class RecapSwitchView: NSView {
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.backgroundColor = NSColor.black.cgColor
    layer?.masksToBounds = true
  }
  required init?(coder: NSCoder) {
    super.init(coder: coder)
    wantsLayer = true
    layer?.backgroundColor = NSColor.black.cgColor
  }
  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer?.sublayers?.forEach { $0.frame = bounds }
    CATransaction.commit()
  }
  func insert(_ video: AVPlayerLayer) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    video.frame = bounds
    layer?.insertSublayer(video, at: 0)
    CATransaction.commit()
  }
}
struct RecapLoop: NSViewRepresentable {
  let clip: Clip
  let muted: Bool
  let paused: Bool
  @MainActor final class Coordinator {
    final class Slot {
      let id: String
      let token = UUID()
      let player = AVQueuePlayer()
      let layer = AVPlayerLayer()
      var looper: AVPlayerLooper?
      var ready: NSKeyValueObservation?
      init(_ clip: Clip) {
        id = clip.id
        player.isMuted = true
        player.automaticallyWaitsToMinimizeStalling = true
        looper = AVPlayerLooper(
          player: player, templateItem: AVPlayerItem(url: clipPlaybackURL(clip)))
        layer.player = player
        layer.videoGravity = .resizeAspectFill
        layer.backgroundColor = NSColor.black.cgColor
      }
      func stop() {
        ready?.invalidate()
        ready = nil
        player.pause()
        looper?.disableLooping()
        player.removeAllItems()
        looper = nil
        layer.player = nil
        layer.removeFromSuperlayer()
      }
    }
    private(set) var active: Slot?
    private(set) var pending: Slot?
    private var desiredMuted = false
    private var desiredPaused = false
    func update(_ view: RecapSwitchView, clip: Clip, muted: Bool, paused: Bool) {
      desiredMuted = muted
      desiredPaused = paused
      if active?.id == clip.id {
        pending?.stop()
        pending = nil
        applyActive()
        return
      }
      if pending?.id == clip.id {
        applyActive()
        return
      }
      pending?.stop()
      let next = Slot(clip)
      pending = next
      // Prepare under the still-visible active layer. Never allow audio
      // from a pending player, even if its item is already playing.
      view.insert(next.layer)
      let token = next.token
      next.ready = next.layer.observe(\.isReadyForDisplay, options: [.initial, .new]) {
        [weak self] layer, _ in
        guard layer.isReadyForDisplay else { return }
        DispatchQueue.main.async { self?.activate(token) }
      }
      next.player.play()
      applyActive()
    }
    func activate(_ token: UUID) {
      guard let next = pending, next.token == token, next.layer.isReadyForDisplay else { return }
      next.ready?.invalidate()
      next.ready = nil
      active?.stop()
      active = next
      pending = nil
      applyActive()
    }
    private func applyActive() {
      guard let active else { return }
      active.player.isMuted = desiredMuted
      if desiredPaused {
        active.player.pause()
      } else if active.player.rate == 0 {
        active.player.play()
      }
    }
    func stop() {
      pending?.stop()
      active?.stop()
      pending = nil
      active = nil
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeNSView(context: Context) -> RecapSwitchView { RecapSwitchView(frame: .zero) }
  func updateNSView(_ v: RecapSwitchView, context: Context) {
    context.coordinator.update(v, clip: clip, muted: muted, paused: paused)
  }
  static func dismantleNSView(_ nsView: RecapSwitchView, coordinator: Coordinator) {
    coordinator.stop()
  }
}
struct RecapCard: View {
  let r: DailyReport
  var liveClip: Clip? = nil
  var muted: Bool = false
  var paused: Bool = false
  var overlayOnly = false
  var showStats = true
  var poster: NSImage? = nil
  var quoteOverride: String? = nil
  var body: some View {
    ZStack(alignment: .topLeading) {
      if overlayOnly {
        Color.clear
        // Match the live video treatment, leaving transparent pixels for the source clip.
        if showStats {
          LinearGradient(
            colors: [.black.opacity(0.88), .black.opacity(0.52), .black.opacity(0.20)],
            startPoint: .leading, endPoint: .trailing)
          LinearGradient(
            stops: [
              .init(color: .black.opacity(0.22), location: 0), .init(color: .clear, location: 0.35),
              .init(color: .black.opacity(0.68), location: 0.66),
              .init(color: .black.opacity(0.86), location: 1),
            ], startPoint: .top, endPoint: .bottom)
        }
      } else if let clip = liveClip {
        RecapLoop(clip: clip, muted: muted, paused: paused).frame(width: 960, height: 540).clipped()
          .allowsHitTesting(false)
        // Preserve the same player when switching between video and statistics.
        if showStats {
          LinearGradient(
            colors: [.black.opacity(0.88), .black.opacity(0.52), .black.opacity(0.20)],
            startPoint: .leading, endPoint: .trailing)
          LinearGradient(
            stops: [
              .init(color: .black.opacity(0.22), location: 0), .init(color: .clear, location: 0.35),
              .init(color: .black.opacity(0.68), location: 0.66),
              .init(color: .black.opacity(0.86), location: 1),
            ], startPoint: .top, endPoint: .bottom)
        }
      } else if let poster {
        Image(nsImage: poster).resizable().scaledToFill().frame(width: 960, height: 540).clipped()
        if showStats {
          LinearGradient(
            colors: [.black.opacity(0.88), .black.opacity(0.52), .black.opacity(0.20)],
            startPoint: .leading, endPoint: .trailing)
          LinearGradient(
            stops: [
              .init(color: .black.opacity(0.22), location: 0), .init(color: .clear, location: 0.35),
              .init(color: .black.opacity(0.68), location: 0.66),
              .init(color: .black.opacity(0.86), location: 1),
            ], startPoint: .top, endPoint: .bottom)
        }
      } else {
        Color(red: 0.042, green: 0.044, blue: 0.049)
        HStack(spacing: 0) {
          Spacer(minLength: 0)
          ZStack {
            if let img = NSImage(contentsOf: rootDir.appendingPathComponent("web/hero.jpg")) {
              Image(nsImage: img).resizable().scaledToFill()
            }
            LinearGradient(
              colors: [Color(red: 0.042, green: 0.044, blue: 0.049), .black.opacity(0.35)],
              startPoint: .leading, endPoint: .trailing)
            LinearGradient(
              colors: [.black.opacity(0.03), Color(red: 0.042, green: 0.044, blue: 0.049)],
              startPoint: .top, endPoint: .bottom)
          }.frame(width: 410, height: 286).clipped()
        }.frame(maxWidth: .infinity, alignment: .topTrailing)
      }
      VStack(alignment: .leading, spacing: 0) {
        HStack {
          wordmark.hidden()
          Spacer()
          Text(ruDate(parseDay(r.date), "dd.MM.yyyy")).font(
            .system(size: 12, weight: .medium, design: .monospaced)
          ).tracking(0.8).foregroundStyle(Color.white.opacity(0.85)).lineLimit(1).fixedSize(
            horizontal: true, vertical: false)
        }
        Spacer().frame(height: 21)
        HStack(alignment: .bottom, spacing: 31) {
          VStack(alignment: .leading, spacing: 7) {
            Text("DONE TODAY").font(.system(size: 11, weight: .semibold, design: .monospaced))
              .tracking(1.3).foregroundStyle(reportGreen)
            Text(String(format: "%02d", r.done)).font(
              .system(size: 84, weight: .light, design: .default)
            ).tracking(-2).monospacedDigit().foregroundStyle(.white).lineLimit(1)
              .minimumScaleFactor(0.35).frame(width: 318, height: 108, alignment: .leading)
              .layoutPriority(2)
            Text(momentumServerText(r.headline)).font(.system(size: 23, weight: .semibold))
              .tracking(-0.5).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.65)
          }.frame(width: 320, alignment: .leading)
          Spacer(minLength: 0)
          VStack(alignment: .trailing, spacing: 9) {
            Text(quoteOverride ?? liveClip?.quote ?? r.quote).font(
              .system(size: 24, weight: .medium)
            ).tracking(-0.65).multilineTextAlignment(.trailing).foregroundStyle(.white).lineLimit(2)
              .fixedSize(horizontal: false, vertical: true)
              .frame(width: 330, alignment: .trailing)
            Text("THE DAILY RECORD").font(.system(size: 10, weight: .medium, design: .monospaced))
              .tracking(1.3).foregroundStyle(Color.white.opacity(0.6))
          }.padding(.bottom, 5)
        }
        Spacer().frame(height: 20)
        Rectangle().fill(.white.opacity(0.13)).frame(height: 1)
        HStack(alignment: .top, spacing: 0) {
          stat(
            L("ПЛАН"), r.planned > 0 ? "\(r.plannedDone)/\(r.planned)" : "—",
            r.planned > 0 ? r.percent + L(" выполнено") : L("Не назначен"))
          separator
          stat(L("ФОКУС"), timeLabel(r.focusSeconds), LT("{0} сессий", ["\(r.sessionCount)"]))
          separator
          stat(
            L("ЗАПИСИ"), "\(r.captured)",
            LT("{0} идей · {1} заметок", ["\(r.ideas)", "\(r.notes)"]))
        }.padding(.vertical, 17)
        Rectangle().fill(.white.opacity(0.13)).frame(height: 1)
        HStack {
          Text(L("Выполненные задачи")).font(.system(size: 12, weight: .semibold))
          Spacer()
          Text("00:00 — 24:00").font(.system(size: 10, design: .monospaced)).foregroundStyle(
            Color.white.opacity(0.5))
        }.padding(.top, 16).padding(.bottom, 8)
        RecapLine(points: r.timeline).frame(height: 75)
        HStack {
          ForEach(["00", "06", "12", "18", "24"], id: \.self) { v in
            Text(v).font(.system(size: 10, design: .monospaced)).foregroundStyle(
              Color.white.opacity(0.48))
            if v != "24" { Spacer() }
          }
        }.padding(.top, 5)
      }.padding(31).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(showStats ? 1 : 0)
      wordmark.padding(31)
    }.frame(width: 960, height: 540).clipped().overlay(
      Rectangle().stroke(.white.opacity(showStats ? 0.11 : 0), lineWidth: 1)
    )
    .foregroundStyle(.white).environment(\.colorScheme, .dark)
  }
  var wordmark: some View {
    Text("momentum.").font(.system(size: 21, weight: .semibold)).tracking(-0.9).foregroundStyle(
      .white
    ).shadow(color: .black.opacity(showStats ? 0 : 0.80), radius: 3, x: 0, y: 1)
  }
  var separator: some View {
    Rectangle().fill(.white.opacity(0.10)).frame(width: 1, height: 58).padding(.horizontal, 21)
  }
  func stat(_ label: String, _ value: String, _ detail: String) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(label).font(.system(size: 10, weight: .medium, design: .monospaced)).tracking(1)
        .foregroundStyle(Color.white.opacity(0.55))
      Text(value).font(.system(size: 27, weight: .medium)).tracking(-0.8).monospacedDigit()
        .foregroundStyle(.white).lineLimit(1)
      Text(detail).font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}
struct DailyRecapScreen: View {
  @ObservedObject var store: Store
  let initialDay: String
  var play: (Clip) -> Void
  var playReward: ((Clip, String) -> Void)? = nil
  var goToTasks: () -> Void = {}
  var viewed: (String) -> Void = { _ in }
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var cardReveal = 1.0
  @State private var rewardPoster: NSImage?
  @State private var rewardBlurPoster: NSImage?
  @State private var videoOnly = false
  @AppStorage("momentum.recap.presentation.openedDays.v1") private var openedDays = ""
  @AppStorage("momentum.recap.presentation.resetOnce.v1") private var resetOnce = ""
  @State var day = Date()
  @State var report: DailyReport?
  @State var loading = true
  @State var showCalendar = false
  @State var muted = false
  @State var paused = false
  @State var selectedClipID: String?
  @State var expanded = false
  @State var exporting = false
  @State var chooseOwnVideo = false
  @State var importingBackground = false
  @State private var choosingTrack = false
  @State private var choosingBackground = false
  @State private var choosingExport = false
  @State private var exportDestination = "file"
  var localTracks: [MusicTrack] {
    (store.snapshot?.musicTracks ?? []).filter { $0.kind == "local" && $0.path?.isEmpty == false }
      .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }
  var job: RecapRenderJob? {
    guard let j = store.recapRenderJob, j.date == dayString(day) else { return nil }
    return j
  }
  var rewardEarned: Bool {
    guard let r = report, r.date == dayString(day), r.rewardUnlocked else { return false }
    return store.snapshot.map { RecapReward.unlocked($0, day: r.date) } ?? false
  }
  var rewardOpen: Bool {
    rewardEarned && RewardPresentation.opened(openedDays, day: dayString(day))
  }
  var clip: Clip? {
    guard rewardOpen else { return nil }
    return earnedClip
  }
  private var earnedClip: Clip? {
    guard rewardEarned else { return nil }
    let clips = report?.clips ?? []
    if let id = selectedClipID {
      if let chosen = clips.first(where: { $0.id == id })
        ?? store.snapshot?.media.first(where: { $0.id == id })
      {
        return chosen
      }
      if let j = job, j.clip?.id == id { return j.clip }
    }
    if let id = report?.activeClipId, let chosen = clips.first(where: { $0.id == id }) {
      return chosen
    }
    return clips.first
  }
  private func openReward(_ report: DailyReport) {
    guard rewardEarned, report.date == dayString(day), !rewardOpen else { return }
    // Open only the original card, never another screen or overlay.
    // Presentation storage cannot unlock an unearned reward.
    paused = true
    cardReveal = 0
    videoOnly = false
    openedDays = RewardPresentation.record(openedDays, day: report.date)
  }
  private func revealCard() {
    withAnimation(
      reduceMotion ? .easeOut(duration: 0.10) : .timingCurve(0.39, 0.0, 0.25, 1.0, duration: 1.55)
    ) { cardReveal = 1 }
  }
  var reportKey: String {
    let d = dayString(day)
    return d + "|"
      + (store.snapshot.map { RecapRevision.stamp($0, day: d, includeClips: true) } ?? "") + "|"
      + (job?.clip?.id ?? "")
  }
  func nextBackground() {
    guard rewardOpen, let clips = report?.clips, !clips.isEmpty else { return }
    let index = clips.firstIndex(where: { $0.id == clip?.id }) ?? 0
    let next = clips[(index + 1) % clips.count].id
    let target = dayString(day)
    Task { @MainActor in
      do {
        _ = try await store.request(
          "recap/background", method: "POST", data: ["date": target, "clip_id": next])
        if dayString(day) == target {
          selectedClipID = nil
          paused = false
          await fetch()
        }
      } catch { store.error = error.localizedDescription }
    }
  }
  var backgroundBusy: Bool { store.recapRenderBusy || store.focusRenderBusy || importingBackground }
  func startEdit(trackID: String? = nil) {
    guard rewardOpen else { return }
    choosingTrack = false
    let target = dayString(day)
    Task { await store.rerollRecap(target, trackID: trackID) }
  }
  private func playbackAction(_ symbol: String, _ title: String, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      Image(systemName: symbol).font(.system(size: 14, weight: .medium)).frame(
        width: 36, height: 34
      ).contentShape(Rectangle())
    }
    .buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false)).help(title)
    .accessibilityLabel(title)
  }
  private var playbackControls: some View {
    HStack(spacing: 2) {
      playbackAction(
        paused ? "play.fill" : "pause.fill", paused ? L("Продолжить фон") : L("Приостановить фон")
      ) { paused.toggle() }
      playbackAction(
        muted ? "speaker.slash" : "speaker.wave.2", muted ? L("Включить звук") : L("Выключить звук")
      ) { muted.toggle() }
      if (report?.clips.count ?? 0) > 1 {
        playbackAction("forward.end", L("Следующий эдит")) { nextBackground() }
      }
      Rectangle().fill(hairline).frame(width: 1, height: 22).padding(.horizontal, 4)
      Button {
        withAnimation(.easeInOut(duration: 0.23)) { videoOnly.toggle() }
      } label: {
        HStack(spacing: 5) {
          Image(systemName: videoOnly ? "film" : "chart.bar.xaxis")
          Text(videoOnly ? rewardText("Видео", "Video") : rewardText("Итоги", "Recap"))
        }
        .font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 8).frame(height: 34)
        .contentShape(Rectangle())
      }.buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false)).help(
        videoOnly
          ? rewardText("Показать итоги", "Show daily record")
          : rewardText("Только видео", "Video only"))
    }.foregroundStyle(uiTone.opacity(0.9)).padding(4).background(
      surface.opacity(0.72), in: RoundedRectangle(cornerRadius: 10)
    ).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hairline))
  }
  private var backgroundAction: some View {
    Button {
      choosingBackground = true
    } label: {
      HStack(spacing: 7) {
        Image(systemName: "wand.and.stars")
        Text(rewardText("Фон и музыка", "Video & music"))
      }
    }.buttonStyle(MomentumGlassStyle()).disabled(backgroundBusy)
  }
  private var exportAction: some View {
    Button {
      exportDestination = "file"
      choosingExport = true
    } label: {
      if exporting {
        ProgressView().controlSize(.small)
        Text(L("Сохраняю…"))
      } else {
        Label(rewardText("Экспорт / X", "Export / X"), systemImage: "square.and.arrow.up")
      }
    }.buttonStyle(MomentumPrimaryStyle()).disabled(exporting)
  }
  var rerollControls: some View {
    VStack(alignment: .leading, spacing: 9) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 10) {
          backgroundAction
          Spacer(minLength: 7)
          if clip != nil { playbackControls }
          Spacer(minLength: 7)
          exportAction
        }.fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 9) {
          HStack {
            backgroundAction
            Spacer()
            exportAction
          }
          if clip != nil {
            HStack {
              Spacer()
              playbackControls
              Spacer()
            }
          }
        }
      }
      if let j = job, j.status == "running" {
        ProgressView(value: min(1, max(0, j.progress))).tint(accent)
        HStack {
          Text(momentumServerText(j.stage)).font(.caption).foregroundStyle(.secondary)
          Spacer()
          Text("\(Int(j.progress*100))%").font(.caption.monospacedDigit()).foregroundStyle(accent)
        }
      } else if let j = job, j.status == "failed" {
        Text(momentumServerText(j.error ?? L("Ошибка монтажа"))).font(.caption).foregroundStyle(
          .orange)
      } else if let j = job, j.status == "complete", let track = j.track {
        Text(track + (j.style.map { " · " + $0 } ?? "")).font(.caption).foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
  }
  private func afterBackgroundMenu(_ action: @escaping () -> Void) {
    choosingBackground = false
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: action)
  }
  private func afterExportMenu(_ action: @escaping () -> Void) {
    choosingExport = false
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: action)
  }
  private func actionRow(
    _ title: String, _ detail: String, icon: String, enabled: Bool = true,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 12) {
        Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(accent)
          .frame(width: 25)
        VStack(alignment: .leading, spacing: 4) {
          Text(title).font(.system(size: 14, weight: .medium))
          Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
        }
        Spacer(minLength: 5)
        Image(systemName: "chevron.right").font(.system(size: 11, weight: .medium)).foregroundStyle(
          .secondary)
      }.padding(12).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }.buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: enabled, pressed: false))
      .disabled(!enabled).opacity(enabled ? 1 : 0.45)
  }
  private var backgroundOptions: some View {
    VStack(alignment: .leading, spacing: 9) {
      MomentumModalHeader(
        title: rewardText("Фон и музыка", "Video & music"),
        subtitle: rewardText(
          "Выбери, как создать следующий эдит.", "Choose how to create the next edit."),
        close: { choosingBackground = false })
      actionRow(
        L("Случайный трек"),
        rewardText(
          "Новый монтаж на случайную музыку из библиотеки.", "New edit using random library music."),
        icon: "shuffle", enabled: !backgroundBusy && !localTracks.isEmpty
      ) { afterBackgroundMenu { startEdit() } }
      Line()
      actionRow(
        L("Выбрать трек"),
        rewardText("Укажи свою музыку перед монтажом.", "Pick your music before rendering."),
        icon: "music.note.list", enabled: !backgroundBusy
      ) { afterBackgroundMenu { choosingTrack = true } }
      Line()
      actionRow(
        L("Своё видео"),
        rewardText("Использовать готовый MP4 или MOV.", "Use an existing MP4 or MOV."),
        icon: "film", enabled: !backgroundBusy
      ) { afterBackgroundMenu { chooseOwnVideo = true } }
    }.padding(28).frame(width: 485).background(ink)
  }
  private func exportOptions(_ r: DailyReport) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      MomentumModalHeader(
        title: rewardText("Экспорт итогов", "Export recap"),
        subtitle: rewardText(
          "Сохрани файл или подготовь публикацию в X.", "Save a file or prepare a post in X."),
        close: { choosingExport = false })
      MomentumTabs(
        selection: $exportDestination,
        items: [
          ("file", rewardText("Сохранить файл", "Save file")),
          ("x", rewardText("Поделиться в X", "Share on X")),
        ])
      if exportDestination == "x" {
        Text(
          rewardText(
            "После экспорта откроется редактор X. Прикрепи сохранённый файл и подтверди публикацию.",
            "After export, X's composer opens. Attach the saved file and confirm your post.")
        ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      if let clip {
        actionRow(
          rewardText("Итоги с видео", "Recap video"),
          rewardText(
            "Видео, статистика, дата и подпись Momentum.",
            "Video, statistics, date and Momentum signature."), icon: "chart.bar.xaxis"
        ) {
          let share = exportDestination == "x"
          afterExportMenu { exportVideo(r, clip, includeStats: true, shareToX: share) }
        }
        Line()
        actionRow(
          rewardText("Только эдит", "Edit only"),
          rewardText(
            "Без графиков, с подписью Momentum.", "No charts, with the Momentum signature."),
          icon: "film"
        ) {
          let share = exportDestination == "x"
          afterExportMenu { exportVideo(r, clip, includeStats: false, shareToX: share) }
        }
        Line()
      }
      actionRow(
        rewardText("Карточка PNG", "PNG card"),
        rewardText("Статичная карточка дневных итогов.", "Static daily recap card."), icon: "photo"
      ) {
        let share = exportDestination == "x"
        afterExportMenu { export(r, shareToX: share) }
      }
    }.padding(28).frame(width: 510).background(ink)
  }

  var body: some View {
    GeometryReader { geo in
      ScrollView {
        VStack(alignment: .leading, spacing: 23) {
          HStack(alignment: .bottom) {
            Heading(title: L("Итоги дня"), subtitle: ruDate(day, "EEEE, d MMMM yyyy"))
            Spacer()
            HStack(spacing: 10) {
              Button {
                day = Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day
              } label: {
                Image(systemName: "chevron.left")
              }.buttonStyle(MomentumGlassStyle())
              MomentumDateField(
                title: L("Дата отчёта"), selection: $day, maximum: parseDay(initialDay)
              ).frame(width: 156)
              Button {
                day = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day
              } label: {
                Image(systemName: "chevron.right")
              }.buttonStyle(MomentumGlassStyle()).disabled(dayString(day) >= initialDay)
            }
          }
          if let r = report {
            // The card's position and size stay identical before, during and after reveal.
            HStack(spacing: 8) {
              Image(systemName: rewardOpen ? "lock.open.fill" : "lock").foregroundStyle(
                rewardEarned ? accent : Color.secondary)
              Text(
                rewardEarned ? L("Награда заработана") : rewardText("Награда дня", "Daily reward")
              ).font(.headline)
              Spacer()
              Text(LT("{0} задач выполнено", [String(r.done)])).font(.caption).foregroundStyle(
                .secondary)
            }
            InlineRewardCard(
              r: r, clip: clip, poster: rewardPoster, blurPoster: rewardBlurPoster, earned: rewardEarned, opened: rewardOpen,
              progress: cardReveal, muted: muted, paused: paused, videoOnly: videoOnly,
              action: goToTasks, unlock: { openReward(r) })
            if rewardOpen { rerollControls }
            HStack {
              Text(L("Ритм недели")).font(.headline)
              Spacer()
              Text(L("Выполненные задачи")).font(.caption).foregroundStyle(.secondary)
            }
            Chart(r.history) { d in
              BarMark(
                x: .value(L("День"), parseDay(d.date), unit: .day), y: .value(L("Сделано"), d.count)
              ).foregroundStyle(reportGreen.opacity(0.68)).cornerRadius(3)
            }
            .chartXAxis {
              AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.abbreviated))
              }
            }.chartYAxis { AxisMarks(position: .leading) }.frame(height: 105)
            Line()
            DisclosureGroup(isExpanded: $expanded) {
              VStack(alignment: .leading, spacing: 13) {
                Text(momentumServerText(r.message)).font(.subheadline).foregroundStyle(.secondary)
                  .fixedSize(horizontal: false, vertical: true)
                HStack {
                  Text(L("Что сделано")).font(.headline)
                  Spacer()
                  Text("\(r.completed.count)").font(.headline).foregroundStyle(.secondary)
                }
                if r.completed.isEmpty {
                  Text(L("На эту дату нет завершённых задач.")).foregroundStyle(.secondary).padding(
                    .vertical, 8)
                }
                ForEach(r.completed) { e in
                  HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(reportGreen)
                    VStack(alignment: .leading, spacing: 4) {
                      Text(e.title).font(.body.weight(.medium))
                      Text(e.project).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(String(e.completed.dropFirst(11).prefix(5))).font(
                      .caption.monospacedDigit()
                    ).foregroundStyle(.secondary)
                  }.padding(.vertical, 7)
                  Line()
                }
                if !r.projectTotals.isEmpty {
                  Text(L("По проектам")).font(.headline)
                  ForEach(r.projectTotals) { p in
                    HStack {
                      Circle().fill(Color(hex: p.color)).frame(width: 8, height: 8)
                      Text(p.name)
                      Spacer()
                      Text("\(p.count)").monospacedDigit()
                    }.padding(.vertical, 3)
                  }
                }
              }.padding(.top, 13)
            } label: {
              Label(L("Подробности дня"), systemImage: "list.bullet").font(.headline)
            }
          } else if loading {
            ProgressView().frame(maxWidth: .infinity).padding(45)
          } else {
            ContentUnavailableView(
              L("Итоги недоступны"), systemImage: "chart.line.uptrend.xyaxis",
              description: Text(L("Не удалось загрузить отчёт. Попробуй ещё раз.")))
          }
        }.padding(geo.size.width < 730 ? 20 : 36).frame(maxWidth: 1800).frame(maxWidth: .infinity)
      }.momentumScrollEdge()
    }.onAppear {
      day = parseDay(initialDay)
      if !resetOnce.isEmpty {
        openedDays = RewardPresentation.remove(openedDays, day: resetOnce)
        resetOnce = ""
      }
    }.onChange(of: dayString(day)) { _, _ in
      selectedClipID = nil
      rewardPoster = nil
      rewardBlurPoster = nil
      videoOnly = false
      cardReveal = 1
      paused = false
    }
    .task(id: rewardOpen) {
      guard rewardOpen, cardReveal < 1 else { return }
      do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
      guard !Task.isCancelled, rewardOpen else { return }
      revealCard()
      do { try await Task.sleep(for: .milliseconds(reduceMotion ? 130 : 1590)) } catch { return }
      guard !Task.isCancelled, rewardOpen else { return }
      paused = false
    }
    .task(id: earnedClip?.id) {
      guard let clip = earnedClip else {
        rewardPoster = nil
        rewardBlurPoster = nil
        return
      }
      let gen = AVAssetImageGenerator(asset: AVURLAsset(url: clipPlaybackURL(clip)))
      gen.appliesPreferredTrackTransform = true
      gen.maximumSize = CGSize(width: 960, height: 540)
      if let image = try? await gen.image(at: .zero), !Task.isCancelled, earnedClip?.id == clip.id {
        rewardPoster = NSImage(cgImage: image.image, size: .zero)
        rewardBlurPoster = RewardPosterBlur.make(image.image)
      }
    }.onChange(of: job?.clip?.id) { _, v in
      if v != nil {
        selectedClipID = nil
        paused = false
      }
    }.fileImporter(
      isPresented: $chooseOwnVideo, allowedContentTypes: [.mpeg4Movie, .quickTimeMovie]
    ) { result in
      if case .success(let url) = result {
        let target = dayString(day)
        Task { await importOwnBackground(url, day: target) }
      }
    }.task(id: reportKey) { await fetch() }
    .momentumSheet(isPresented: $choosingBackground) { backgroundOptions }
    .momentumSheet(isPresented: $choosingExport) {
      if let r = report, rewardOpen { exportOptions(r) }
    }
    .momentumSheet(isPresented: $choosingTrack) {
      RecapTrackPicker(
        tracks: localTracks, busy: backgroundBusy, choose: { id in startEdit(trackID: id) },
        close: { choosingTrack = false })
    }
  }
  func fetch() async {
    let selected = dayString(day)
    let key = reportKey
    let stamp = store.snapshot.map { RecapRevision.stamp($0, day: selected) } ?? ""
    if report?.date != selected {
      report = nil
      loading = true
    }
    defer { if !Task.isCancelled && reportKey == key { loading = false } }
    do {
      let d = try await store.request("recap?date=" + selected)
      guard !Task.isCancelled, reportKey == key else { return }
      let fresh = try store.decoder.decode(DailyReport.self, from: d)
      report = fresh
      if selected == store.snapshot?.today && !stamp.isEmpty { viewed(stamp) }
    } catch {
      guard !Task.isCancelled, reportKey == key else { return }
      if report == nil { store.error = error.localizedDescription }
    }
  }

  @MainActor func importOwnBackground(_ url: URL, day target: String) async {
    guard rewardOpen, !importingBackground else { return }
    importingBackground = true
    defer { importingBackground = false }
    do {
      var payload = try filePayload(url)
      payload["theme"] = "recap"
      let data = try await store.request("media", method: "POST", data: payload)
      let imported = try store.decoder.decode(Clip.self, from: data)
      _ = try await store.request(
        "recap/background", method: "POST", data: ["date": target, "clip_id": imported.id])
      await store.refresh()
      if dayString(day) == target {
        selectedClipID = nil
        paused = false
        await fetch()
      }
    } catch { store.error = error.localizedDescription }
  }

  @MainActor func exportVideo(
    _ r: DailyReport, _ clip: Clip, includeStats: Bool? = nil, shareToX: Bool = false
  ) {
    guard rewardOpen, r.date == dayString(day) else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.mpeg4Movie]
    panel.nameFieldStringValue = "Momentum-" + r.date + ".mp4"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    let renderer = ImageRenderer(
      content: RecapCard(
        r: r, overlayOnly: true, showStats: includeStats ?? !videoOnly, quoteOverride: clip.quote))
    renderer.scale = 2
    renderer.isOpaque = false
    guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:])
    else {
      store.error = L("Не удалось создать видео-слой")
      return
    }
    exporting = true
    Task {
      defer { exporting = false }
      do {
        let video = try await store.request(
          "recap/export", method: "POST",
          data: ["clip_id": clip.id, "date": r.date, "overlay": png.base64EncodedString()])
        try video.write(to: url, options: .atomic)
        if shareToX {
          MomentumXShare.openComposer(for: url, text: "Momentum. " + r.date)
        } else {
          NSWorkspace.shared.activateFileViewerSelecting([url])
        }
      } catch { store.error = error.localizedDescription }
    }
  }
  @MainActor func export(_ r: DailyReport, shareToX: Bool = false) {
    let renderer = ImageRenderer(content: RecapCard(r: r))
    renderer.scale = 2
    guard let img = renderer.nsImage, let tiff = img.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:])
    else {
      store.error = L("Не удалось создать PNG")
      return
    }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    panel.nameFieldStringValue = "Momentum-" + r.date + ".png"
    if panel.runModal() == .OK, let url = panel.url {
      do {
        try png.write(to: url, options: .atomic)
        if shareToX { MomentumXShare.openComposer(for: url, text: "Momentum. " + r.date) }
      } catch { store.error = error.localizedDescription }
    }
  }
}
enum RecapReward {
  static func unlocked(_ s: Snapshot, day: String) -> Bool {
    day <= s.today
      && s.entries.contains {
        $0.kind == "task" && String(($0.completed ?? "").prefix(10)) == day
          && String($0.created.prefix(10)) <= day
      }
  }
}
// The local presentation remembers only that a genuinely earned day was opened.
// A restored preference never authorizes report playback, export, or an unearned reward.
enum RewardPresentation {
  static func opened(_ value: String, day: String) -> Bool {
    value.split(separator: ",").contains(Substring(day))
  }
  static func remove(_ value: String, day: String) -> String {
    value.split(separator: ",").filter { $0 != Substring(day) }.joined(separator: ",")
  }
  static func record(_ value: String, day: String) -> String {
    guard day.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil else {
      return value
    }
    var known = Set(
      value.split(separator: ",").map(String.init).filter {
        $0.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil
      })
    known.insert(day)
    return known.sorted().joined(separator: ",")
  }
}
private func rewardText(_ ru: String, _ en: String) -> String { momentumIsEnglish() ? en : ru }
// A single irregular pressure front for the blur and all dust depths.
// The distance is radial, but a grain's original pixel and the mask share
// exactly the same angular profile. Depth changes flight, not its release.
enum RewardWaveFront {
  static func profile(_ angle: Double) -> Double {
    1 + 0.10 * sin(5 * angle + 0.3) + 0.062 * sin(9 * angle - 0.8)
      + 0.038 * sin(3 * angle + 1.9) + 0.015 * sin(14 * angle + 0.2)
  }
  static func scale(_ size: CGSize) -> Double {
    max(1, hypot(Double(size.width / 2), Double(size.height / 2))) * 1.65
  }
  static func arrival(_ point: CGPoint, size: CGSize) -> Double {
    let dx = Double(point.x - size.width / 2)
    let dy = Double(point.y - size.height / 2)
    return hypot(dx, dy) / (scale(size) * profile(atan2(dy, dx)))
  }
  static func contour(size: CGSize, radius: Double) -> Path {
    let cx = Double(size.width / 2)
    let cy = Double(size.height / 2)
    var path = Path()
    for i in 0..<192 {
      let angle = Double(i) * 2 * Double.pi / 192
      let r = max(0, radius) * profile(angle)
      let point = CGPoint(x: cx + cos(angle) * r, y: cy + sin(angle) * r)
      if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    path.closeSubpath()
    return path
  }
}

private struct RewardDustSeed {
  let x: Double
  let y: Double
  let depth: Double
  let phase: Double
  let intensity: Double
  let size: Double
  let shape: Double
  let tone: Int
  let ribbon: Bool

  // Keep the distribution fixed across SwiftUI updates. A uniform field
  // mixed with two wisps is deliberate: no rows, noisy flicker or tiling.
  static let field: [Self] = {
    var state: UInt32 = 4419
    func random() -> Double {
      state = state &* 1_664_525 &+ 1_013_904_223
      return Double(state) / 4_294_967_296
    }
    return (0..<3_600).map { _ in
      let ribbon = random() < 0.34
      let rawX = random(), rawY = random()
      let phase = random() * 2 * Double.pi
      let depth = pow(random(), 1.7)
      let gaussian = sqrt(-2 * log(max(0.015, rawY))) * cos(phase)
      let track = random() < 0.5 ? 0.34 : 0.70
      let curvedY = track + 0.10 * sin(rawX * 8 + track * 9)
        + 0.045 * sin(rawX * 19 - track * 4) + gaussian * 0.045
      let tint = random()
      let tone = tint < 0.24 ? 0 : tint < 0.48 ? 1 : tint < 0.73 ? 2
        : tint < 0.91 ? 3 : tint < 0.985 ? 4 : 5
      return Self(
        x: rawX, y: ribbon ? min(1.02, max(-0.02, curvedY)) : rawY, depth: depth,
        phase: phase, intensity: pow(random(), 1.45), size: random(), shape: random(),
        tone: tone, ribbon: ribbon)
    }
  }()
}

private struct RewardDustGrain {
  let point: CGPoint
  let width: CGFloat
  let height: CGFloat
  let alpha: Double
  let halo: Double
  let angle: Double
  let tone: Int

  static func sample(_ seed: RewardDustSeed, size: CGSize, progress: Double, time: Double)
    -> Self
  {
    let cx = Double(size.width / 2), cy = Double(size.height / 2)
    let near = pow(seed.depth, 1.8)
    let foreground = pow(seed.depth, 7)
    let eddy = seed.x * 6.4 + seed.y * 4.1 + time * 0.22
    let air = seed.ribbon ? 1.18 : 1.0
    // Tiny, bounded idle airflow continues seamlessly when the user clicks.
    // These are also the precise starting points used for mask arrival.
    let x = seed.x * Double(size.width)
      + air * (2.1 + near * 6) * sin(eddy + seed.phase)
    let y = seed.y * Double(size.height)
      + air * (1.7 + near * 5) * cos(eddy * 0.87 + seed.phase)
    let origin = CGPoint(x: x, y: y)
    let dx = x - cx, dy = y - cy
    let radial = max(0.001, hypot(dx, dy))
    let maxRadius = max(1, hypot(cx, cy))
    let nx = dx / radial, ny = dy / radial
    let arrival = RewardWaveFront.arrival(origin, size: size)
    let flight = max(0, min(1, (progress - arrival) / 0.245))
    let wave = sin(Double.pi * flight)
    let pressure = 0.5 - 0.5 * cos(Double.pi * flight)
    let perspective = 1 + wave * (0.10 + near * 0.36)
    let push = maxRadius * (0.24 + near * 0.55 + seed.size * 0.20) * pressure
    let curl = maxRadius * wave * (0.026 + near * 0.065)
      * sin(seed.phase + atan2(dy, dx) * 3)
    let px = cx + (dx + nx * push - ny * curl) * perspective
    let py = cy + (dy + ny * push + nx * curl) * perspective
    let flicker = 0.91 + 0.09 * sin(time * 0.48 + seed.phase)
    let brightness = (0.22 + 0.37 * near + 0.35 * seed.intensity) * flicker
      * (seed.ribbon ? 1.22 : 0.94)
    let fade = pow(max(0, 1 - flight), 1.05) * max(0, min(1, (1 - progress) / 0.10))
    let alpha = min(0.94, (brightness + wave * (0.12 + near * 0.45)) * fade)
    let base = (0.85 + near * 1.25 + foreground * 1.25 + seed.size * 0.85)
      * (0.78 + seed.intensity * 0.30)
    let diameter = max(0.45, base * (1 + near * wave * 0.96) * (1 - 0.30 * flight))
    let stretch = max(0, (seed.shape - 0.73) / 0.27)
    let streak = 1 + stretch * (0.35 + wave * (0.72 + near * 0.44))
    return Self(
      point: CGPoint(x: px, y: py), width: CGFloat(diameter * streak),
      height: CGFloat(diameter * (1 - 0.32 * stretch)), alpha: alpha,
      halo: min(0.52, (0.18 + 0.31 * near + 0.25 * wave) * alpha),
      angle: flight > 0 ? atan2(dy, dx) + 0.26 * sin(seed.phase) : -0.5 + 0.6 * sin(seed.phase),
      tone: seed.tone)
  }
}

struct RewardVeil: View, Animatable {
  var progress: Double = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var animatableData: Double {
    get { progress }
    set { progress = newValue }
  }
  // Match the site's green dust, including occasional mint and muted amber.
  private static let palette = [
    Color(red: 0.17, green: 0.43, blue: 0.27),
    Color(red: 0.25, green: 0.68, blue: 0.43),
    Color(red: 0.46, green: 0.86, blue: 0.61),
    Color(red: 0.80, green: 0.98, blue: 0.79),
    Color(red: 0.27, green: 0.78, blue: 0.70),
    Color(red: 0.83, green: 0.88, blue: 0.47),
  ]
  private func ellipse(_ point: CGPoint, width: CGFloat, height: CGFloat, angle: Double) -> Path {
    let shape = Path(ellipseIn: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
    return shape.applying(
      CGAffineTransform(rotationAngle: angle).concatenating(
        CGAffineTransform(translationX: point.x, y: point.y)))
  }
  private func field(time: Double) -> some View {
    Canvas { context, size in
      guard size.width > 0, size.height > 0, progress < 1 else { return }
      let p = reduceMotion ? 0 : max(0, min(1, progress))
      let fade = reduceMotion ? max(0, 1 - progress) : 1
      let count = min(RewardDustSeed.field.count, max(700, Int(size.width * size.height / 124)))
      // Batch by colour + luminance. At most 180 draws, rather than thousands
      // of individual glow effects; no offscreen bloom or raster pass per grain.
      let bins = 10
      var halos = Array(repeating: Path(), count: Self.palette.count * bins)
      var haze = Array(repeating: Path(), count: Self.palette.count * bins)
      var cores = Array(repeating: Path(), count: Self.palette.count * bins)
      for seed in RewardDustSeed.field.prefix(count) {
        let grain = RewardDustGrain.sample(seed, size: size, progress: p, time: time)
        guard grain.alpha > 0.025, grain.point.x > -12, grain.point.x < size.width + 12,
          grain.point.y > -12, grain.point.y < size.height + 12
        else { continue }
        let coreBin = min(bins - 1, Int(grain.alpha * Double(bins)))
        cores[grain.tone * bins + coreBin].addPath(
          ellipse(grain.point, width: grain.width, height: grain.height, angle: grain.angle))
        if grain.halo > 0.055 {
          let haloBin = min(bins - 1, Int(grain.halo * Double(bins)))
          halos[grain.tone * bins + haloBin].addPath(
            ellipse(grain.point, width: grain.width * 1.9, height: grain.height * 1.9,
                    angle: grain.angle))
          haze[grain.tone * bins + haloBin].addPath(
            ellipse(grain.point, width: grain.width * 3.1, height: grain.height * 3.1,
                    angle: grain.angle))
        }
      }
      for tone in Self.palette.indices {
        for bin in 0..<bins {
          let index = tone * bins + bin
          let opacity = (Double(bin) + 0.5) / Double(bins) * fade
          if !haze[index].isEmpty {
            context.fill(haze[index], with: .color(Self.palette[tone].opacity(opacity * 0.08)))
          }
          if !halos[index].isEmpty {
            context.fill(halos[index], with: .color(Self.palette[tone].opacity(opacity * 0.21)))
          }
          if !cores[index].isEmpty {
            context.fill(cores[index], with: .color(Self.palette[tone].opacity(opacity)))
          }
        }
      }
    }
  }
  var body: some View {
    // One persistent canvas follows the same timebase through lock + reveal.
    // Stop updating completely after reveal; no idle work behind live video.
    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || progress >= 1)) {
      timeline in
      field(time: reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate)
    }.allowsHitTesting(false).accessibilityHidden(true)
  }
}

// The pressure front cuts through the blur, not the live native video layer.
// Feather only the moving boundary; both mask and dust use RewardWaveFront.
struct RewardWaveMask: View, Animatable {
  var progress: Double
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var animatableData: Double {
    get { progress }
    set { progress = newValue }
  }
  var body: some View {
    if reduceMotion {
      Color.white.opacity(max(0, 1 - progress))
    } else if progress <= 0 {
      Color.white
    } else if progress >= 1 {
      Color.clear
    } else {
      Canvas { context, size in
        let front = RewardWaveFront.scale(size) * progress
        let feather = max(7.0, min(15.0, Double(size.width) * 0.013))
        let inner = max(0, front - feather), outer = front + feather
        var exterior = Path(CGRect(origin: .zero, size: size))
        exterior.addPath(RewardWaveFront.contour(size: size, radius: outer))
        context.fill(exterior, with: .color(.white), style: FillStyle(eoFill: true))
        let bands = 12
        for i in 0..<bands {
          let t0 = Double(i) / Double(bands)
          let t1 = Double(i + 1) / Double(bands)
          var band = RewardWaveFront.contour(size: size, radius: inner + (outer - inner) * t1)
          band.addPath(RewardWaveFront.contour(size: size, radius: inner + (outer - inner) * t0))
          let t = (t0 + t1) / 2
          context.fill(band, with: .color(.white.opacity(t * t * (3 - 2 * t))),
            style: FillStyle(eoFill: true))
        }
      }
    }
  }
}

// Generate the blur once from the already-gated still. A cached opaque
// surface cannot double the live stats, even while the feather passes a label.
enum RewardPosterBlur {
  private static let context = CIContext(options: [.cacheIntermediates: false])
  static func make(_ image: CGImage) -> NSImage? {
    let source = CIImage(cgImage: image)
    let radius = max(10, min(30, source.extent.width / 34))
    let blurred = source.clampedToExtent()
      .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
      .cropped(to: source.extent)
    guard let result = context.createCGImage(blurred, from: source.extent) else { return nil }
    return NSImage(cgImage: result, size: .zero)
  }
}
private struct LockedRewardSurface: View {
  let poster: NSImage?
  var body: some View {
    GeometryReader { geo in
      ZStack {
        Color(hex: "101513")
        if let poster {
          Image(nsImage: poster).resizable().scaledToFill().frame(
            width: geo.size.width, height: geo.size.height
          ).opacity(0.34).clipped()
        }
        LinearGradient(
          colors: [.black.opacity(0.60), Color.black.opacity(0.12), .black.opacity(0.62)],
          startPoint: .topLeading, endPoint: .bottomTrailing)
      }
    }
  }
}
struct LockedRecapReward: View {
  let r: DailyReport
  var earned: Bool = false
  var action: () -> Void
  var unlock: () -> Void = {}
  var body: some View {
    GeometryReader { geo in
      VStack(alignment: .leading, spacing: 0) {
          HStack {
            Text("MOMENTUM / DAILY RECORD").font(
              .system(size: 10, weight: .medium, design: .monospaced)
            ).tracking(1.7)
            Spacer()
            Text(ruDate(parseDay(r.date), "dd.MM.yyyy")).font(
              .system(size: 10, design: .monospaced))
          }.foregroundStyle(.white.opacity(0.58))
          Spacer(minLength: 12)
          VStack(spacing: geo.size.width < 480 ? 9 : 14) {
            Image(systemName: earned ? "lock.open" : "lock").font(.system(size: 27, weight: .light))
              .foregroundStyle(earned ? reportGreen : Color.white.opacity(0.70))
            Text(
              earned
                ? rewardText("Награда заработана.", "You earned this.")
                : rewardText("Пока закрыто.", "Still locked.")
            ).font(.system(size: geo.size.width < 480 ? 24 : 34, weight: .semibold)).tracking(-1)
              .foregroundStyle(.white).multilineTextAlignment(.center)
            Text(
              earned
                ? rewardText("Открой свой дневной итог.", "Open your daily record.")
                : (r.date == r.today
                  ? rewardText(
                    "Заверши первую настоящую задачу дня.", "Finish your first real task today.")
                  : rewardText(
                    "В этот день не было завершённых задач.", "No tasks were completed that day."))
            )
            .font(.system(size: 13)).foregroundStyle(.white.opacity(0.64)).multilineTextAlignment(
              .center
            ).fixedSize(horizontal: false, vertical: true)
            if earned {
              Button(action: unlock) {
                Label(rewardText("Разблокировать", "Unlock"), systemImage: "arrow.up.right").font(
                  .system(size: 14, weight: .semibold)
                ).padding(.horizontal, 15).padding(.vertical, 4)
              }.buttonStyle(MomentumPrimaryStyle()).keyboardShortcut(.return, modifiers: [])
            } else if r.date == r.today {
              Button(action: action) { Label(L("Перейти к задачам"), systemImage: "arrow.right") }
                .buttonStyle(MomentumGlassStyle())
            }
          }.frame(maxWidth: .infinity)
          Spacer(minLength: 12)
          HStack {
            Text(
              earned
                ? rewardText("Доступно", "Ready to reveal")
                : rewardText("Выполни одну задачу", "Complete one task")
            ).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.58))
            Spacer()
            Text(earned ? "01 / 01" : "00 / 01").font(.system(size: 11, design: .monospaced))
              .foregroundStyle(earned ? reportGreen : Color.white.opacity(0.55))
          }
          HStack(spacing: 3) {
            Rectangle().fill(earned ? reportGreen : Color.white.opacity(0.19))
            Rectangle().fill(Color.white.opacity(0.07))
            Rectangle().fill(Color.white.opacity(0.07))
          }.frame(height: 2).padding(.top, 8)
      }.padding(geo.size.width < 480 ? 18 : 28)
    }.aspectRatio(16 / 9, contentMode: .fit).environment(\.colorScheme, .dark).accessibilityElement(
      children: .contain)
  }
}
// A Telegram-like spoiler dissolve, in one fixed card. A blurred still
// from the actual edit sharpens and dissolves into the prepared live player.
struct InlineRewardCard: View, Animatable {
  let r: DailyReport
  var clip: Clip? = nil
  var poster: NSImage? = nil
  var blurPoster: NSImage? = nil
  var earned: Bool
  var opened: Bool
  var progress: Double
  var muted = false
  var paused = false
  var videoOnly = false
  var action: () -> Void = {}
  var unlock: () -> Void = {}
  var animatableData: Double {
    get { progress }
    set { progress = newValue }
  }
  // The actual reward gate also governs this presentation. Never instantiate
  // the live player or post-reveal stats from a stale opened preference.
  private var authorized: Bool { earned && opened }
  private var reveal: Double { authorized ? progress : 0 }
  var body: some View {
    ZStack {
      if authorized {
        RecapCardDisplay(
          r: r, clip: clip, muted: muted, paused: paused, showStats: !videoOnly, poster: poster)
      }
      // This opaque cached blur is exactly the same surface the user saw
      // before unlocking. No duplicate recap, scale mismatch or black flash.
      LockedRewardSurface(poster: earned ? blurPoster : nil)
        .mask { RewardWaveMask(progress: reveal) }
        .allowsHitTesting(false).accessibilityHidden(true)
      // One layer only: the same particles stay alive behind the lock copy,
      // then are pushed out as the front passes through their original pixels.
      RewardVeil(progress: reveal)
      LockedRecapReward(r: r, earned: earned, action: action, unlock: unlock)
        .opacity(authorized ? max(0, 1 - reveal * 5.2) : 1)
        .disabled(authorized).allowsHitTesting(!authorized).accessibilityHidden(authorized)
    }.aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 13))
      .overlay(
        RoundedRectangle(cornerRadius: 13).strokeBorder(
          authorized ? hairline : (earned ? reportGreen.opacity(0.33) : Color.white.opacity(0.10))))
  }
}
/// Fits the fixed export canvas to the current content width without clipping.
struct RecapCardDisplay: View {
  let r: DailyReport
  var clip: Clip? = nil
  var muted = false
  var paused = false
  var showStats = true
  var poster: NSImage? = nil
  var body: some View {
    GeometryReader { g in
      let scale = max(0.01, min(g.size.width / 960, g.size.height / 540))
      RecapCard(
        r: r, liveClip: clip, muted: muted, paused: paused, showStats: showStats, poster: poster
      )
      .scaleEffect(scale, anchor: .topLeading)
      .frame(width: 960 * scale, height: 540 * scale, alignment: .topLeading)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }.aspectRatio(16 / 9, contentMode: .fit)
  }
}

struct RecapTrackPicker: View {
  let tracks: [MusicTrack]
  let busy: Bool
  let choose: (String) -> Void
  let close: () -> Void
  @State private var query = ""
  @State private var chosenID: String?
  @FocusState private var searchFocused: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var matching: [MusicTrack] {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return term.isEmpty ? tracks : tracks.filter { $0.name.localizedCaseInsensitiveContains(term) }
  }
  var selected: MusicTrack? { tracks.first { $0.id == chosenID } }
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      MomentumModalHeader(
        title: L("Выбрать трек"),
        subtitle: rewardText("Музыка для нового эдита", "Music for your next edit"), close: close)
      HStack(spacing: 10) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(L("Поиск по названию"), text: $query).textFieldStyle(.plain).focused(
          $searchFocused)
        if !query.isEmpty {
          Button {
            query = ""
          } label: {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
          }.buttonStyle(.plain)
        }
      }.padding(11).background(surface, in: RoundedRectangle(cornerRadius: 8)).overlay(
        RoundedRectangle(cornerRadius: 8).strokeBorder(hairline))
      HStack {
        Text(rewardText("БИБЛИОТЕКА", "LIBRARY")).font(.system(size: 11, weight: .medium)).tracking(
          1
        ).foregroundStyle(muted)
        Spacer()
        Text(String(matching.count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      }
      Group {
        if matching.isEmpty {
          EmptyWorkspace(
            title: tracks.isEmpty ? L("Нет музыки") : L("Ничего не найдено"),
            symbol: "music.note.list",
            detail: tracks.isEmpty
              ? rewardText("Добавь аудиофайл в библиотеку.", "Add an audio file to your library.")
              : rewardText("Попробуй другое название.", "Try another title."))
        } else {
          ScrollViewReader { proxy in
            ScrollView {
              LazyVStack(spacing: 0) {
                ForEach(matching) { track in
                  Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                      chosenID = track.id
                    }
                  } label: {
                    HStack(spacing: 12) {
                      Image(systemName: "waveform").font(.system(size: 15)).foregroundStyle(
                        .secondary
                      ).frame(width: 26)
                      Text(track.name).font(
                        .system(size: 14, weight: chosenID == track.id ? .semibold : .regular)
                      ).lineLimit(2)
                      Spacer(minLength: 5)
                      if chosenID == track.id {
                        Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold))
                          .foregroundStyle(accent)
                      }
                    }.padding(.horizontal, 10).padding(.vertical, 13).frame(minHeight: 49)
                      .background(
                        chosenID == track.id ? uiTone.opacity(0.055) : .clear,
                        in: RoundedRectangle(cornerRadius: 6)
                      )
                      .overlay(alignment: .leading) {
                        Capsule().fill(chosenID == track.id ? accent : .clear).frame(width: 2)
                          .padding(.vertical, 8)
                      }
                      .contentShape(Rectangle())
                  }.buttonStyle(.plain).modifier(
                    MomentumHoverFeedback(enabled: true, pressed: false)
                  )
                  .accessibilityAddTraits(chosenID == track.id ? .isSelected : [])
                  .id(track.id)
                  Line()
                }
              }.padding(.trailing, 4)
            }.onAppear { if let chosenID { proxy.scrollTo(chosenID, anchor: .center) } }
          }
        }
      }.frame(maxWidth: .infinity, minHeight: 270, maxHeight: 300)
      Line()
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 4) {
          Text(selected?.name ?? L("Выбери трек")).font(.system(size: 13, weight: .medium))
            .lineLimit(2)
          Text(rewardText("Только локальные аудиофайлы.", "Local audio files only.")).font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer(minLength: 10)
        Button {
          if let selected { choose(selected.id) }
        } label: {
          Label(L("Создать эдит"), systemImage: "wand.and.stars")
        }.buttonStyle(MomentumPrimaryStyle()).disabled(selected == nil || busy).keyboardShortcut(
          .defaultAction)
      }
    }.padding(28).frame(width: 540).background(ink)
      .onAppear { searchFocused = true }
  }
}
