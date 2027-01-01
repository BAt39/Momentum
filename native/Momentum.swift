import AVKit
import AppKit
import Charts
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

// The native client is a view onto the existing private Momentum server.
#if RECAP_PREVIEW
  let baseURL = URL(
    string: ProcessInfo.processInfo.environment["MOMENTUM_TEST_URL"] ?? "http://127.0.0.1:8765")!
#else
  let baseURL = URL(string: "http://127.0.0.1:8765")!
#endif
let packagedRuntime: URL? = {
  guard let resources = Bundle.main.resourceURL else { return nil }
  let candidate = resources.appendingPathComponent("runtime", isDirectory: true)
  return FileManager.default.fileExists(
    atPath: candidate.appendingPathComponent("momentum.py").path)
    ? candidate : nil
}()
let rootDir =
  packagedRuntime
  ?? (Bundle.main.bundleURL.pathExtension == "app"
    ? Bundle.main.bundleURL.deletingLastPathComponent()
    : URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
let userDataDirectory = FileManager.default.homeDirectoryForCurrentUser
  .appendingPathComponent("Library/Application Support/Momentum/data", isDirectory: true)
let momentumThemeKey = "momentum.appearance.theme.v1"
func momentumThemeColor(_ dark: String, _ light: String) -> Color {
  Color(nsColor: momentumThemeNSColor(dark, light))
}
func momentumThemeNSColor(_ dark: String, _ light: String) -> NSColor {
  func rgb(_ hex: String) -> NSColor {
    let n = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
    return NSColor(
      srgbRed: CGFloat((n >> 16) & 255) / 255, green: CGFloat((n >> 8) & 255) / 255,
      blue: CGFloat(n & 255) / 255, alpha: 1)
  }
  let night = rgb(dark)
  let day = rgb(light)
  return NSColor(
    name: nil,
    dynamicProvider: { appearance in
      appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : day
    })
}
let ink = momentumThemeColor("07070A", "F3F4F1")
let surface = momentumThemeColor("0F1011", "FFFFFF")
let muted = momentumThemeColor("A6A6A6", "626862")
let accent = momentumThemeColor("A6CCB2", "2D7350")
let uiTone = Color.primary
let hairline = uiTone.opacity(0.10)
let criticalAccent = momentumThemeColor("DCC797", "8C621C")
let dangerText = momentumThemeColor("E8AAA7", "A73434")
let momentumExperimentsKey = "momentum.experimental.enabled.v1"
enum MomentumExperiments {
  static let routes: Set<String> = ["canvas", "progress"]
  static func allowed(_ route: String, enabled: Bool) -> Bool { enabled || !routes.contains(route) }
}
extension Color {
  init(hex: String) {
    let v =
      UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xA8BBAB
    self.init(
      red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255,
      blue: Double(v & 255) / 255)
  }
}
struct Project: Codable, Identifiable {
  let id: String
  let name: String
  let color: String
  let created: String
  let activeVersion: String?
  let aliases: String?
}
struct RefFile: Codable, Identifiable {
  let id: String
  let attachment: String
  let attachmentName: String
  let attachmentType: String
  let caption: String?
}
struct Entry: Codable, Identifiable {
  let id: String
  let kind: String
  let title: String
  let body: String
  let project: String?
  let due: String?
  let created: String
  let completed: String?
  let source: String
  let original: String
  let attachments: [RefFile]?
  let versionId: String?
  let noteFolder: String?
  let pinned: Int?
  let updatedAt: String?
  var priority: Int? = nil
  var recurrenceId: String? = nil
  var recurrenceDay: String? = nil
  var priorityRank: Int { max(1, min(5, priority ?? 3)) }
  var done: Bool { completed != nil }
}
func priorityName(_ value: Int) -> String {
  [1: L("Когда будет время"), 2: L("Низкий"), 3: L("Обычный"), 4: L("Высокий"), 5: L("Критичный")][
    value] ?? L("Обычный")
}
func entryOrder(_ a: Entry, _ b: Entry) -> Bool {
  if a.done != b.done { return !a.done }
  let ap = a.kind == "task" ? a.priorityRank : 0
  let bp = b.kind == "task" ? b.priorityRank : 0
  if ap != bp { return ap > bp }
  let ad = a.due ?? "9999"
  let bd = b.due ?? "9999"
  if ad != bd { return ad < bd }
  return a.created == b.created ? a.id < b.id : a.created < b.created
}
// The actual AppKit window owns this band. Do not rely on a page's background
// to style an opaque titlebar in macOS Tahoe.
struct MomentumWindowChrome: NSViewRepresentable {
  var light = false
  final class ChromeView: NSView {
    private weak var observedWindow: NSWindow?
    var light = false
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      NotificationCenter.default.removeObserver(self)
      observedWindow = window
      if let window {
        Self.configure(window, light: light)
        NotificationCenter.default.addObserver(
          self, selector: #selector(chromeChanged(_:)),
          name: NSWindow.didEnterFullScreenNotification, object: window)
        NotificationCenter.default.addObserver(
          self, selector: #selector(chromeChanged(_:)),
          name: NSWindow.didExitFullScreenNotification, object: window)
      }
    }
    @objc private func chromeChanged(_ note: Notification) {
      if let window = observedWindow { Self.configure(window, light: light) }
    }
    deinit { NotificationCenter.default.removeObserver(self) }
    static func updateToolbar(_ window: NSWindow, fullscreen: Bool) {
      // A native toolbar reserves the gray top band even with a transparent titlebar.
      if let toolbar = window.toolbar, toolbar.isVisible == fullscreen {
        toolbar.isVisible = !fullscreen
      }
    }
    static func configure(_ window: NSWindow, light: Bool = false) {
      let theme: NSAppearance.Name = light ? .aqua : .darkAqua
      if window.appearance?.name != theme { window.appearance = NSAppearance(named: theme) }
      let background =
        light
        ? NSColor(srgbRed: 0.953, green: 0.957, blue: 0.945, alpha: 1)
        : NSColor(srgbRed: 0.026, green: 0.029, blue: 0.033, alpha: 1)
      if window.backgroundColor != background { window.backgroundColor = background }
      if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
      window.titleVisibility = .hidden
      window.titlebarSeparatorStyle = .none
      updateToolbar(window, fullscreen: window.styleMask.contains(.fullScreen))
      // Restore the standard traffic lights and primary native full-screen space.
      // Never mutate styleMask while the window is transitioning into full screen.
      if !window.styleMask.contains(.fullScreen) {
        if !window.styleMask.contains(.resizable) { window.styleMask.insert(.resizable) }
        var behavior = window.collectionBehavior
        behavior.remove(.fullScreenAuxiliary)
        behavior.remove(.fullScreenNone)
        behavior.insert(.fullScreenPrimary)
        if behavior != window.collectionBehavior { window.collectionBehavior = behavior }
        if let zoom = window.standardWindowButton(.zoomButton) {
          zoom.isHidden = false
          zoom.isEnabled = true
        }
      }
    }
  }
  func makeNSView(context: Context) -> ChromeView {
    let v = ChromeView(frame: .zero)
    v.light = light
    return v
  }
  func updateNSView(_ v: ChromeView, context: Context) {
    v.light = light
    if let window = v.window { ChromeView.configure(window, light: light) }
  }
}
struct PriorityMark: View {
  let value: Int
  var large = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var color: Color { value == 5 ? criticalAccent : accent }
  var body: some View {
    HStack(alignment: .bottom, spacing: large ? 5 : 3) {
      ForEach(1...5, id: \.self) { i in
        RoundedRectangle(cornerRadius: 1.6).fill(i <= value ? color : uiTone.opacity(0.14))
          .frame(width: large ? 10 : 6, height: (large ? 9 : 6) + CGFloat(i) * (large ? 2.6 : 1.7))
          .frame(height: large ? 23 : 15, alignment: .bottom)
      }
    }.animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: value)
      .accessibilityLabel(L("Приоритет ") + String(value) + L(" из 5, ") + priorityName(value))
  }
}
struct PriorityPicker: View {
  @Binding var value: Int
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private func segment(_ index: Int) -> some View {
    let included = index <= value
    let color: Color = included ? (value == 5 ? criticalAccent : accent) : uiTone.opacity(0.13)
    let height: CGFloat = 9 + CGFloat(index) * 2.6
    return Button {
      value = index
    } label: {
      RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: height)
        .frame(width: 27, height: 35, alignment: .center).contentShape(Rectangle())
    }.buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false))
      .help(priorityName(index) + " · " + String(index) + "/5").accessibilityLabel(
        L("Приоритет ") + String(index)
      )
      .accessibilityAddTraits(index == value ? .isSelected : [])
  }
  var body: some View {
    HStack(spacing: 8) {
      HStack(alignment: .bottom, spacing: 2) { ForEach(1...5, id: \.self) { i in segment(i) } }
        .padding(.horizontal, 4).background(
          uiTone.opacity(0.025), in: RoundedRectangle(cornerRadius: 8))
      VStack(alignment: .leading, spacing: 2) {
        Text(String(value) + "/5").font(.system(size: 12, weight: .semibold, design: .monospaced))
          .contentTransition(.numericText())
        Text(priorityName(value)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
          .minimumScaleFactor(0.8)
      }.frame(width: 112, alignment: .leading)
    }.animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: value)
  }
}
struct PriorityMenu: View {
  let value: Int
  var large = false
  var changed: (Int) -> Void
  @State private var open = false
  @FocusState private var anchorFocused: Bool
  var body: some View {
    Button {
      MomentumDropdownFocus.prepare()
      anchorFocused = true
      DispatchQueue.main.async { open = true }
    } label: {
      PriorityMark(value: value, large: large).padding(.horizontal, 6).frame(
        minWidth: 46, minHeight: 34
      ).contentShape(Rectangle())
    }
    .buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false)).focusable()
    .focusEffectDisabled().focused($anchorFocused).fixedSize()
    .onChange(of: open) { _, visible in
      if !visible {
        MomentumDropdownFocus.finish()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
          if !open {
            MomentumDropdownFocus.finish()
            anchorFocused = true
          }
        }
      }
    }.help(L("Изменить приоритет: ") + priorityName(value))
    .momentumPopover(isPresented: $open, arrowEdge: .bottom) {
      MomentumDropdownPanel(
        title: L("Приоритет"), selection: value,
        items: (1...5).reversed().map { ($0, "\($0) · " + priorityName($0)) },
        choose: {
          changed($0)
          open = false
        }, close: { open = false })
    }
  }
}
struct Clip: Codable, Identifiable {
  let id: String
  let name: String
  let path: String
  let theme: String
  let created: String
  var temporary: Bool? = nil
  var quote: String? = nil
  var displayName: String {
    URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent.replacingOccurrences(
      of: "-", with: " "
    ).replacingOccurrences(of: "01 ", with: "").replacingOccurrences(of: "02 ", with: "")
  }
}
struct Session: Codable, Identifiable {
  let id: String
  let entry: String?
  let seconds: Int
  let started: String
  let finished: String
}
struct DayStat: Codable, Identifiable {
  let date: String
  let count: Int
  let seconds: Int
  var id: String { date }
}
struct Statistics: Codable {
  let done: Int
  let planned: Int
  let plannedDone: Int
  let seconds: Int
  let history: [DayStat]
}
struct Telegram: Codable {
  let configured: Bool
  let owner: Bool
  let voice: Bool
  let username: String
  let pairCode: String
  let health: String
  let lastPoll: String?
  let voiceLanguage: String?
  let voiceModel: String?
  let voiceModels: [String]?
  var available: Bool { configured && (health == "online" || health == "processing") }
  var statusLabel: String {
    if !configured { return L("Telegram не подключён") }
    if !owner { return L("Ожидает привязки") }
    switch health {
    case "online": return L("Telegram онлайн")
    case "processing": return L("Telegram · обработка")
    case "offline": return L("Telegram · нет сети")
    default: return L("Telegram · переподключение")
    }
  }
}
struct Snapshot: Codable {
  let today: String
  let projects: [Project]
  let entries: [Entry]
  let sessions: [Session]
  let media: [Clip]
  let stats: Statistics
  let telegram: Telegram
  let csrf: String
  let versions: [ProjectVersion]?
  let dailyQuote: String?
  let progressGoal: Int?
  let musicTracks: [MusicTrack]?
  let footageCount: Int?
  let noteFolders: [NoteFolder]?
  let noteItems: [NoteItem]?
  let calendarEvents: [CalendarRecord]?
  var recurringTasks: [RecurringTask]? = nil
}
struct APIError: Error, LocalizedError {
  let message: String
  var errorDescription: String? { message }
}
func localAPIKey() -> String {
  #if RECAP_PREVIEW
    if let folder = ProcessInfo.processInfo.environment["MOMENTUM_DATA"],
      let key = try? String(
        contentsOf: URL(fileURLWithPath: folder).appendingPathComponent(".api-key"), encoding: .utf8
      )
    {
      return key.trimmingCharacters(in: .whitespacesAndNewlines)
    }
  #endif
  let candidates = [
    rootDir.appendingPathComponent("data/.api-key"),
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Application Support/Momentum/data/.api-key"),
  ]
  for url in candidates {
    if let key = try? String(contentsOf: url, encoding: .utf8) {
      return key.trimmingCharacters(in: .whitespacesAndNewlines)
    }
  }
  return ""
}
func pathURL(_ path: String) -> URL {
  let url = baseURL.appendingPathComponent(path)
  let key = localAPIKey()
  guard !key.isEmpty,
    path.range(
      of: "^(files|media|music)/[a-f0-9]{32}\\.[a-z0-9]{1,8}$", options: .regularExpression) != nil
  else { return url }
  let code = HMAC<SHA256>.authenticationCode(
    for: Data(url.path.utf8), using: SymmetricKey(data: Data(key.utf8))
  ).map { String(format: "%02x", $0) }.joined()
  var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
  c.queryItems = [URLQueryItem(name: "access", value: code)]
  return c.url ?? url
}
func clipPlaybackURL(_ clip: Clip) -> URL {
  guard !clip.path.contains("/"), !clip.path.contains(".."), !clip.path.isEmpty else {
    return pathURL("media/" + clip.path)
  }
  let local = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Application Support/Momentum/data/media"
  ).appendingPathComponent(clip.path)
  if FileManager.default.isReadableFile(atPath: local.path) { return local }
  return pathURL("media/" + clip.path)
}
func parseDay(_ value: String) -> Date {
  let f = DateFormatter()
  f.dateFormat = "yyyy-MM-dd"
  f.locale = Locale(identifier: "en_US_POSIX")
  return f.date(from: value) ?? .now
}
func dayString(_ date: Date) -> String {
  let f = DateFormatter()
  f.dateFormat = "yyyy-MM-dd"
  f.locale = Locale(identifier: "en_US_POSIX")
  return f.string(from: date)
}
func ruDate(_ date: Date, _ format: String) -> String {
  let f = DateFormatter()
  f.locale = momentumLocale()
  f.dateFormat = format
  return f.string(from: date)
}
func label(_ k: String) -> String {
  ["task": L("Задача"), "idea": L("Идея"), "note": L("Заметка"), "inbox": L("Входящие")][k] ?? k
}
func glyph(_ k: String) -> String {
  ["task": "checkmark.circle", "idea": "lightbulb", "note": "note.text", "inbox": "tray"][k]
    ?? "doc"
}
func timeLabel(_ n: Int) -> String {
  n >= 3600 ? LT("{0}ч {1}м", ["\(n/3600)", "\((n%3600)/60)"]) : LT("{0} мин", ["\(n/60)"])
}
func mediaTime(_ n: Double) -> String {
  guard n.isFinite else { return "0:00" }
  let i = max(0, Int(n))
  return String(format: "%d:%02d", i / 60, i % 60)
}

struct RecapRenderJob: Codable {
  let id: String
  let date: String
  let status: String
  let progress: Double
  let stage: String
  let clip: Clip?
  let track: String?
  let error: String?
  let style: String?
  let soundCount: Int?
  var quote: String? = nil
  var theme: String? = nil
}
@MainActor final class Store: ObservableObject {
  @Published var snapshot: Snapshot?
  @Published var error: String?
  @Published var loading = false
  @Published var online = false
  @Published var recapRenderJob: RecapRenderJob?
  @Published var recapRenderBusy = false
  @Published var focusRenderJob: RecapRenderJob?
  @Published var focusRenderBusy = false
  @Published var focusRenderError: String?
  @Published private(set) var focusPreparedClip: Clip?
  private var focusWarmStarted = false
  private var focusPreparationScheduled = false
  private var focusRetryAfter = Date.distantPast
  private var focusSeen = Set<String>()
  private var startedServer = false
  private var syncedInterfaceLanguage: String?
  private var syncingInterfaceLanguage = false
  private var process: Process?
  let decoder: JSONDecoder = {
    let d = JSONDecoder()
    d.keyDecodingStrategy = .convertFromSnakeCase
    return d
  }()
  func request(_ p: String, method: String = "GET", data: [String: Any]? = nil) async throws -> Data
  {
    guard let url = URL(string: "/api/" + p, relativeTo: baseURL)?.absoluteURL else {
      throw APIError(message: L("Неверный адрес запроса"))
    }
    var req = URLRequest(url: url)
    req.httpMethod = method
    req.timeoutInterval = 240
    req.setValue(localAPIKey(), forHTTPHeaderField: "X-Momentum-Auth")
    if method != "GET" {
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      req.setValue(snapshot?.csrf ?? "", forHTTPHeaderField: "X-Momentum-Key")
      req.httpBody = try JSONSerialization.data(withJSONObject: data ?? [:])
    }
    let (body, response) = try await URLSession.shared.data(for: req)
    guard let h = response as? HTTPURLResponse, (200..<300).contains(h.statusCode) else {
      let msg =
        (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["error"] as? String
        ?? L("Сервер не подтвердил действие")
      throw APIError(message: msg)
    }
    return body
  }
  func syncInterfaceLanguage(_ lang: String) async {
    guard online, ["ru", "en"].contains(lang), syncedInterfaceLanguage != lang,
      !syncingInterfaceLanguage
    else { return }
    syncingInterfaceLanguage = true
    defer { syncingInterfaceLanguage = false }
    do {
      _ = try await request("preferences", method: "POST", data: ["interface_language": lang])
      syncedInterfaceLanguage = lang
    } catch { syncedInterfaceLanguage = nil }
  }
  func startIfNeeded() {
    guard !startedServer else { return }
    startedServer = true
    let service = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/LaunchAgents/app.momentum.server.plist")
    if FileManager.default.fileExists(atPath: service.path) {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
      p.arguments = ["kickstart", "gui/\(getuid())/app.momentum.server"]
      p.standardOutput = FileHandle.nullDevice
      p.standardError = FileHandle.nullDevice
      try? p.run()
      return
    }
    let paths = [
      rootDir.appendingPathComponent("python/bin/python3.12").path,
      rootDir.appendingPathComponent(".venv/bin/python").path,
      FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        ".local/bin/python3.12"
      ).path, "/opt/homebrew/bin/python3", "/usr/bin/python3",
    ]
    let py = paths.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/python3"
    let file = rootDir.appendingPathComponent("momentum.py")
    guard FileManager.default.fileExists(atPath: file.path) else { return }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: py)
    p.arguments = [file.path, "--port", "8765"]
    p.currentDirectoryURL = rootDir
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
    env["MOMENTUM_TZ"] = TimeZone.current.identifier
    if let runtime = packagedRuntime {
      env["MOMENTUM_DATA"] = userDataDirectory.path
      env["PYTHONHOME"] = runtime.appendingPathComponent("python").path
      env["PYTHONDONTWRITEBYTECODE"] = "1"
      env.removeValue(forKey: "PYTHONPATH")
    }
    p.environment = env
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do {
      try p.run()
      process = p
    } catch { self.error = L("Не удалось запустить локальный сервер") }
  }
  func refresh() async {
    do {
      let d = try await request("state")
      snapshot = try decoder.decode(Snapshot.self, from: d)
      online = true
    } catch {
      online = false
      if snapshot == nil && !startedServer {
        startIfNeeded()
        try? await Task.sleep(for: .milliseconds(800))
        do {
          snapshot = try decoder.decode(Snapshot.self, from: try await request("state"))
          online = true
        } catch { self.error = L("Локальный сервер недоступен. Проверь запуск Momentum.") }
      }
    }
  }
  @discardableResult func mutate(
    _ p: String, _ method: String = "POST", _ data: [String: Any] = [:]
  ) async -> Bool {
    do {
      _ = try await request(p, method: method, data: data)
      await refresh()
      return true
    } catch {
      self.error = error.localizedDescription
      return false
    }
  }
  func rerollRecap(_ day: String, trackID: String? = nil) async {
    guard !recapRenderBusy else { return }
    recapRenderBusy = true
    defer { recapRenderBusy = false }
    do {
      var payload: [String: Any] = ["date": day]
      if let trackID { payload["track_id"] = trackID }
      var job = try decoder.decode(
        RecapRenderJob.self, from: try await request("recap/reroll", method: "POST", data: payload))
      recapRenderJob = job
      while job.status == "running" {
        try await Task.sleep(for: .milliseconds(850))
        job = try decoder.decode(
          RecapRenderJob.self, from: try await request("recap/reroll/" + job.id))
        recapRenderJob = job
      }
      if job.status == "complete" {
        await refresh()
      } else {
        error = job.error ?? L("Не удалось создать эдит. Старый фон остался.")
      }
    } catch { self.error = error.localizedDescription }
  }
  func prewarmFocus(force: Bool = false) {
    guard force || (!focusWarmStarted && Date() >= focusRetryAfter) else { return }
    prepareFocus(userInitiated: force)
  }
  private func prepareFocus(userInitiated: Bool) {
    if let clip = focusPreparedClip, let snapshot,
      !snapshot.media.contains(where: { $0.id == clip.id })
    {
      focusPreparedClip = nil
    }
    guard !focusPreparationScheduled, !focusRenderBusy, focusPreparedClip == nil else { return }
    guard online, !recapRenderBusy else {
      if userInitiated {
        focusRenderError =
          !online
          ? (momentumIsEnglish()
            ? "Reconnect to Momentum and try again." : "Восстанови связь с Momentum и повтори.")
          : (momentumIsEnglish()
            ? "Wait for the daily edit to finish, then try again."
            : "Дождись завершения эдита итогов и повтори.")
      }
      return
    }
    guard
      snapshot?.musicTracks?.contains(where: { $0.kind == "local" && $0.path?.isEmpty == false })
        == true, (snapshot?.footageCount ?? 0) >= 8
    else {
      if userInitiated {
        focusRenderError =
          momentumIsEnglish()
          ? "Add music and enough video sources to create an edit."
          : "Добавь музыку и достаточно исходников для эдита."
      }
      return
    }
    focusPreparationScheduled = true
    focusWarmStarted = true
    focusRenderError = nil
    Task {
      defer { focusPreparationScheduled = false }
      if let fresh = await generateFocusEdit() {
        focusPreparedClip = fresh
      } else {
        focusWarmStarted = false
        focusRetryAfter = Date().addingTimeInterval(60)
      }
    }
  }
  // Non-mutating preview: merely drawing Today cannot consume an edit.
  func peekFocus(excluding: String? = nil) -> Clip? {
    guard let snapshot else { return nil }
    let all = snapshot.media.filter { $0.theme == "focus" }
    let clean = all.filter { $0.quote?.isEmpty == false }
    let pool = clean.isEmpty ? all : clean
    let available = pool.filter { $0.id != excluding }
    let prepared = focusPreparedClip.flatMap { p in available.first { $0.id == p.id } }
    let fresh = available.filter { !focusSeen.contains($0.id) }
    let source = fresh.isEmpty ? available : fresh
    let preferred = source.filter { $0.name.hasPrefix("Focus Edit") }
    let ordered = (preferred.isEmpty ? source : preferred).sorted { a, b in
      a.created == b.created ? a.id > b.id : a.created > b.created
    }
    return prepared ?? ordered.first ?? (excluding == nil ? pool.first : nil)
  }
  func readyFocus(excluding: String? = nil) -> Clip? {
    let choice = peekFocus(excluding: excluding)
    if let choice {
      focusSeen.insert(choice.id)
      if choice.id == focusPreparedClip?.id { focusPreparedClip = nil }
    }
    return choice
  }
  // Warm the next edit only after the current video is explicitly opened.
  // One background job at a time; it never replaces the clip being watched.
  func replenishFocus() { prepareFocus(userInitiated: false) }
  func generateFocusEdit() async -> Clip? {
    guard !focusRenderBusy else { return nil }
    focusRenderBusy = true
    focusRenderJob = nil
    focusRenderError = nil
    defer { focusRenderBusy = false }
    do {
      var job = try decoder.decode(
        RecapRenderJob.self, from: try await request("focus/render", method: "POST", data: [:]))
      focusRenderJob = job
      while job.status == "running" {
        try await Task.sleep(for: .milliseconds(850))
        job = try decoder.decode(
          RecapRenderJob.self, from: try await request("focus/render/" + job.id))
        focusRenderJob = job
      }
      guard job.status == "complete", let clip = job.clip, clip.theme == "focus" else {
        focusRenderError = momentumServerText(job.error ?? L("Ошибка монтажа"))
        return nil
      }
      await refresh()
      return clip
    } catch {
      focusRenderError = momentumServerText(error.localizedDescription)
      return nil
    }
  }
  func project(_ id: String?) -> Project? { snapshot?.projects.first { $0.id == id } }
  func toggle(_ e: Entry) {
    Task { _ = await mutate("entries/" + e.id, "PATCH", ["done": !e.done]) }
  }
  func addTask(_ title: String, _ due: String, project: String? = nil) async -> Bool {
    guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
    return await mutate(
      "entries", "POST",
      ["title": title, "kind": "task", "due": due, "project": project as Any? ?? NSNull()])
  }
  func export() {
    guard let s = snapshot else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.json]
    panel.nameFieldStringValue = "momentum-\(s.today).json"
    if panel.runModal() == .OK, let url = panel.url {
      do {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(
          Export(projects: s.projects, entries: s.entries, sessions: s.sessions))
        try data.write(to: url, options: .atomic)
      } catch { self.error = error.localizedDescription }
    }
  }
  struct Export: Codable {
    let projects: [Project]
    let entries: [Entry]
    let sessions: [Session]
  }
}
struct FocusRecord: Codable {
  var target: String?
  var total: Int = 1500
  var elapsed: Int = 0
  var began: Date?
}
@MainActor final class FocusClock: ObservableObject {
  @Published var value: FocusRecord
  init() {
    if let d = UserDefaults.standard.data(forKey: "nativeFocus"),
      let v = try? JSONDecoder().decode(FocusRecord.self, from: d)
    {
      value = v
    } else {
      value = FocusRecord()
    }
  }
  var used: Int {
    min(
      value.total,
      value.elapsed + (value.began.map { max(0, Int(Date().timeIntervalSince($0))) } ?? 0))
  }
  var remaining: Int { max(0, value.total - used) }
  func save() {
    if let d = try? JSONEncoder().encode(value) {
      UserDefaults.standard.set(d, forKey: "nativeFocus")
    }
    objectWillChange.send()
  }
  func toggle() {
    if value.began != nil {
      value.elapsed = used
      value.began = nil
    } else if remaining > 0 {
      value.began = .now
    }
    save()
  }
  func reset(_ mins: Int, target: String? = nil) {
    value = FocusRecord(target: target, total: mins * 60)
    save()
  }
  func tick() {
    if value.began != nil {
      if remaining == 0 {
        value.elapsed = value.total
        value.began = nil
        save()
      } else {
        objectWillChange.send()
      }
    }
  }
}
struct EntryRequest: Identifiable {
  let id = UUID()
  var entry: Entry?
  var kind: String = "task"
  var project: String?
  var due: String?
  var version: String?
}
struct ProjectRequest: Identifiable {
  let id = UUID()
  var project: Project?
}
struct PlayerRequest: Identifiable {
  let id = UUID()
  let clip: Clip
  let recap: Bool
  var rewardDay: String? = nil
}
struct RootView: View {
  @AppStorage(momentumLanguageKey) private var interfaceLanguage = "ru"
  @AppStorage(momentumThemeKey) private var theme = "dark"
  @StateObject var store = Store()
  @StateObject var clock = FocusClock()
  @StateObject var calendarSync = CalendarSync()
  @StateObject private var releaseMonitor = ReleaseUpdateMonitor.shared
  @State var selection: String? = "today"
  @AppStorage("momentum.x.profile.v1") private var xProfileData = Data()
  @AppStorage(MomentumXLocalProfile.storageKey) private var localXHandle = ""
  private var profileNickname: String {
    MomentumXAPIMode.enabled
      ? MomentumXOAuth.greetingName(profileData: xProfileData)
      : MomentumXLocalProfile.greeting(localXHandle)
  }
  @AppStorage(momentumExperimentsKey) private var experimentsEnabled = false
  @AppStorage("momentum.profile.welcomeEnabled.v1") private var welcomeEnabled = true
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var welcomePending =
    UserDefaults.standard.object(forKey: "momentum.profile.welcomeEnabled.v1") as? Bool ?? true
  @State private var welcomeDate = Date()
  private var showWelcome: Bool {
    welcomePending && welcomeEnabled && current == "today" && editor == nil
  }
  private func dismissWelcome() {
    guard welcomePending else { return }
    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.58)) { welcomePending = false }
  }
  @AppStorage("momentumRecapSeenRevision.v1") private var seenRecapRevision = ""
  var recapRevision: String { store.snapshot.map { RecapRevision.stamp($0, day: $0.today) } ?? "" }
  var recapUnread: Bool { RecapRevision.unread(current: recapRevision, seen: seenRecapRevision) }
  @State var editor: EntryRequest?
  @State var projectEditor: ProjectRequest?
  @State var versionProject: Project?
  @State var searching = false
  @State private var showSupport = false
  @State var capture = false
  @State var focus = false
  @State var playing: PlayerRequest?
  @State var importClip = false
  @State var deleteClip: Clip?
  @State var settingsTab = "telegram"
  @State var loadingImport = false
  @State var chosenTheme = "focus"
  let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
  var current: String {
    let route = selection ?? "today"
    return MomentumExperiments.allowed(route, enabled: experimentsEnabled) ? route : "today"
  }
  private func navigate(_ route: String) {
    if MomentumExperiments.allowed(route, enabled: experimentsEnabled) {
      selection = route
    } else {
      settingsTab = "experimental"
      selection = "settings"
    }
  }
  var nav: [(String, String, String)] {
    [
      ("today", L("Сегодня"), "sun.max"), ("inbox", L("Входящие"), "tray"),
      ("tasks", L("Задачи"), "checkmark.circle"), ("ideas", L("Идеи"), "lightbulb"),
      ("calendar", L("Календарь"), "calendar"),
    ]
  }
  var body: some View {
    NavigationSplitView {
      MomentumSidebar(
        selection: $selection, projects: store.snapshot?.projects ?? [],
        inboxCount: store.snapshot?.entries.filter { $0.kind == "inbox" }.count ?? 0,
        recapUnread: recapUnread,
        focusText: clock.value.began != nil || clock.used > 0
          ? mediaTime(Double(clock.remaining)) : nil, search: { searching = true },
        capture: { capture = true }, newProject: { projectEditor = ProjectRequest() },
        openFocus: { focus = true }, experimentsEnabled: experimentsEnabled,
        updateTag: releaseMonitor.availableTag, openSupport: { showSupport = true }
      )
      .navigationTitle("")
      .navigationSplitViewColumnWidth(min: 205, ideal: 222, max: 258)

    } detail: {
      ZStack {
        WorkspaceBackdrop().ignoresSafeArea()
        if current == "help" {
          ProjectHelpScreen(releaseMonitor: releaseMonitor, openSupport: { showSupport = true }, navigate: { navigate($0) }).frame(
            maxWidth: .infinity, maxHeight: .infinity)
        } else if let s = store.snapshot {
          Group {
            if let r = playing,
              r.clip.theme != "recap" || RecapReward.unlocked(s, day: r.rewardDay ?? s.today)
            {
              PlayerScreen(item: r.clip, recap: r.recap, stats: s.stats, close: { playing = nil })
                .id(r.id)
            } else if current == "today" {
              TodayScreen(
                store: store, s: s, new: { editor = $0 }, play: { pickClip($0) },
                beginFocus: { id in
                  if clock.used == 0 && clock.value.began == nil { clock.reset(25, target: id) }
                  focus = true
                }, openRecap: { selection = "recap" }, openProgress: { navigate("progress") },
                experimentsEnabled: experimentsEnabled)
            } else if current == "settings" {
              SettingsScreen(
                store: store, calendarSync: calendarSync, section: settingsTab,
                onSectionChange: { settingsTab = $0 }, releaseMonitor: releaseMonitor)
            } else if current == "notes" {
              NotesWorkspace(store: store, s: s, openEntry: { editor = EntryRequest(entry: $0) })
            } else if current == "calendar" {
              CalendarScreen(
                store: store, s: s, sync: calendarSync,
                openEntry: { editor = EntryRequest(entry: $0) })
            } else if current == "canvas" {
              ResearchCanvasScreen(
                store: store, snapshot: s, openEntry: { editor = EntryRequest(entry: $0) })
            } else if current == "progress" {
              ProgressScreen(store: store, s: s)
            } else if current == "recap" {
              DailyRecapScreen(
                store: store, initialDay: s.today,
                play: { m in playing = PlayerRequest(clip: m, recap: true) },
                playReward: { m, d in playing = PlayerRequest(clip: m, recap: true, rewardDay: d) },
                goToTasks: { selection = "today" },
                viewed: { revision in seenRecapRevision = revision })
            } else if current == "momentum" {
              MomentumScreen(store: store, s: s, showSourceTools: experimentsEnabled)
            } else {
              EntriesScreen(
                store: store, s: s, mode: current, new: { editor = $0 },
                edit: { editor = EntryRequest(entry: $0) },
                projectEdit: { projectEditor = ProjectRequest(project: $0) },
                versionOpen: { versionProject = $0 })
            }
          }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        } else {
          VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text(L("Подключение к Momentum")).foregroundStyle(.secondary)
            Button(L("Повторить")) { Task { await store.refresh() } }
          }
        }
      }
      .modifier(WorkspacePageArrival(route: current))
      .overlay(alignment: .bottomTrailing) {
        if !store.online && store.snapshot != nil {
          Button {
            Task { await store.refresh() }
          } label: {
            Label(
              momentumIsEnglish() ? "Reconnect" : "Восстановить связь", systemImage: "wifi.slash"
            ).font(.caption)
          }
          .buttonStyle(MomentumGlassStyle()).padding(16).help(
            L("Связь с сервером потеряна. Переподключаюсь…"))
        }
      }
      .navigationTitle("")
      .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)

    }
    .id(interfaceLanguage)
    .modifier(
      WorkspacePageArrival(route: interfaceLanguage + "-" + theme, strength: 0.62, duration: 0.38)
    )
    .environment(\.locale, momentumLocale())
    .navigationSplitViewStyle(.balanced)
    .disclosureGroupStyle(MomentumDisclosureStyle())
    .tint(accent)
    .background(
      MomentumWindowChrome(light: theme == "light").frame(width: 0, height: 0).allowsHitTesting(
        false)
    )
    .preferredColorScheme(theme == "light" ? .light : .dark)
    .frame(minWidth: 800, minHeight: 550)
    .task {
      while !Task.isCancelled {
        await releaseMonitor.check()
        do { try await Task.sleep(for: .seconds(30 * 60)) } catch { break }
      }
    }
    .task {
      await store.refresh()
      await store.syncInterfaceLanguage(interfaceLanguage)
      store.prewarmFocus()
      await calendarSync.syncPending(store)
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(6))
        guard !Task.isCancelled else { break }
        await store.refresh()
        await store.syncInterfaceLanguage(interfaceLanguage)
        store.prewarmFocus()
        await calendarSync.syncPending(store)
      }
    }
    .onChange(of: interfaceLanguage) { _, lang in Task { await store.syncInterfaceLanguage(lang) } }
    .onReceive(ticker) { _ in clock.tick() }
    .onChange(of: recapRevision, initial: true) { _, value in
      if seenRecapRevision.isEmpty && !value.isEmpty { seenRecapRevision = value }
    }
    .allowsHitTesting(editor == nil && !showWelcome)
    .accessibilityHidden(editor != nil || showWelcome)
    // The splash is a sibling of the entire split view, not a detail-column overlay.
    // Mount it before the first network snapshot; side navigation never flashes at launch.
    .modifier(
      FullWindowWelcome(
        presented: showWelcome, nickname: profileNickname, date: welcomeDate,
        plan: store.online
          ? store.snapshot.map {
            WelcomePlan(snapshot: $0, localDay: WelcomeGreeting.localDay(welcomeDate))
          } : nil, dismiss: dismissWelcome)
    )
    .overlay {
      ZStack {
        if let r = editor {
          EntryEditor(store: store, request: r, onClose: { editor = nil }).id(r.id)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ink).transition(.opacity.combined(with: .offset(x: reduceMotion ? 0 : 12)))
        }
      }.animation(reduceMotion ? nil : .easeInOut(duration: 0.23), value: editor?.id)
    }
    .momentumSheet(item: $projectEditor) { r in ProjectEditor(store: store, project: r.project) }
    .momentumSheet(item: $versionProject) { p in
      ProjectHistorySheet(
        store: store, projectID: p.id,
        openEntry: { e in
          versionProject = nil
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { editor = EntryRequest(entry: e) }
        })
    }
    .momentumSheet(isPresented: $capture) { CaptureEditor(store: store) }
    .momentumSheet(isPresented: $showSupport) { ProjectSupportPanel(close: { showSupport = false }) }
    .momentumSheet(isPresented: $searching) {
      SearchPalette(
        store: store,
        select: { e in
          searching = false
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { editor = EntryRequest(entry: e) }
        },
        nav: { v in
          searching = false
          navigate(v)
        })
    }
    .onChange(of: selection) { _, _ in
      playing = nil
      dismissWelcome()
    }
    .onChange(of: experimentsEnabled) { _, enabled in
      if !enabled, let route = selection, !MomentumExperiments.allowed(route, enabled: false) {
        selection = "today"
      }
    }
    .onChange(of: welcomeEnabled) { _, enabled in if !enabled { dismissWelcome() } }
    .onChange(of: editor?.id) { _, id in if id != nil { dismissWelcome() } }
    .momentumSheet(isPresented: $focus) { FocusScreen(store: store, clock: clock) }
    .momentumSheet(isPresented: $importClip) { ImportVideo(store: store) }
    .momentumConfirmation(
      L("Убрать видео из библиотеки?"),
      isPresented: Binding(get: { deleteClip != nil }, set: { if !$0 { deleteClip = nil } }),
      confirm: L("Убрать")
    ) {
      if let c = deleteClip { Task { _ = await store.mutate("media/" + c.id, "DELETE") } }
      deleteClip = nil
    }
    .alert(
      "Momentum",
      isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })
    ) {
      Button("OK") { store.error = nil }
    } message: {
      Text(momentumServerText(store.error ?? ""))
    }
  }
  func pickClip(_ theme: String) -> Clip? {
    guard let s = store.snapshot else { return nil }
    if theme == "recap" && !RecapReward.unlocked(s, day: s.today) { return nil }
    let choices = s.media.filter { $0.theme == theme }
    if choices.isEmpty {
      importClip = true
      return nil
    }
    let last = UserDefaults.standard.string(forKey: "nativeLast-" + theme)
    let candidates = choices.filter { $0.id != last }
    guard let c = (candidates.isEmpty ? choices : candidates).randomElement() else { return nil }
    UserDefaults.standard.set(c.id, forKey: "nativeLast-" + theme)
    return c
  }
}
// A restrained sidebar independent of the platform List selection tint.
// The route indicator is the only selected-state decoration; labels use stable weights.
struct MomentumSidebar: View {
  @Binding var selection: String?
  let projects: [Project]
  let inboxCount: Int
  let recapUnread: Bool
  let focusText: String?
  let search: () -> Void
  let capture: () -> Void
  let newProject: () -> Void
  let openFocus: () -> Void
  var experimentsEnabled = false
  var updateTag: String? = nil
  var openSupport: () -> Void = {}
  @Environment(\.openURL) private var openURL
  @Namespace private var indicator
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private var current: String { selection ?? "today" }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SidebarCommandDeck(search: search, capture: capture).padding(.horizontal, 13).padding(
        .vertical, 10)
      ScrollView(showsIndicators: false) {
        VStack(alignment: .leading, spacing: 3) {
          row("today", L("Сегодня"), "sun.max")
          row("inbox", L("Входящие"), "tray", count: inboxCount)
          row("tasks", L("Задачи"), "checkmark.circle")
          row("ideas", L("Идеи"), "lightbulb")
          row("calendar", L("Календарь"), "calendar")
          section(L("Личное"))
          row("notes", L("Заметки"), "note.text")
          if experimentsEnabled { row("canvas", "Canvas", "point.3.connected.trianglepath.dotted") }
          section("Momentum")
          row("recap", L("Итоги дня"), "chart.line.uptrend.xyaxis", unread: recapUnread)
          row("momentum", L("Музыка"), "music.note.list")
          if experimentsEnabled { row("progress", L("Карта прогресса"), "square.grid.3x3") }
          section(L("Проекты"))
          ForEach(projects) { project in
            row(project.id, project.name, "folder", projectColor: Color(hex: project.color))
          }
          Button(action: newProject) {
            HStack(spacing: 10) {
              Image(systemName: "plus").font(.system(size: 12, weight: .medium)).frame(width: 19)
              Text(L("Новый проект")).font(.system(size: 13))
              Spacer()
            }
            .foregroundStyle(muted).padding(.horizontal, 11).frame(height: 32).contentShape(
              Rectangle())
          }.buttonStyle(SidebarRoutePress())
          Line().padding(.vertical, 12).padding(.horizontal, 10)
          row("settings", L("Настройки"), "gearshape")
          row("help", helpCopy("О проекте", "About & help"), "questionmark.circle")
        }.padding(.horizontal, 12).padding(.top, 3).padding(.bottom, 12)
      }.momentumScrollEdge()
      Button(action: openSupport) {
        HStack(spacing: 10) {
          Image(systemName: "heart").font(.system(size: 12, weight: .medium)).foregroundStyle(accent).frame(width: 19)
          Text(helpCopy("Поддержать проект", "Support the project")).font(.system(size: 12.5, weight: .medium))
          Spacer(minLength: 0)
        }.foregroundStyle(muted).padding(.horizontal, 11).frame(height: 32).contentShape(Rectangle())
      }.buttonStyle(SidebarRoutePress()).padding(.horizontal, 12).padding(.bottom, 7)
      if let updateTag {
        Button { openURL(MomentumPublicLinks.website) } label: {
          HStack(spacing: 9) {
            Image(systemName: "arrow.down.circle").foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 3) {
              Text(helpCopy("Есть обновление", "Update available")).font(.system(size: 12, weight: .semibold))
              Text(updateTag).font(.caption2).monospacedDigit().foregroundStyle(muted)
            }
            Spacer(minLength: 0)
            Image(systemName: "arrow.up.right").font(.system(size: 10)).foregroundStyle(muted)
          }.frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(MomentumGlassStyle()).padding(.horizontal, 12).padding(.bottom, 10)
      }
      if let focusText {
        Line().padding(.horizontal, 12)
        Button(action: openFocus) {
          HStack(spacing: 9) {
            Image(systemName: "timer").foregroundStyle(accent)
            Text(L("Фокус")).foregroundStyle(.secondary)
            Spacer()
            Text(focusText).monospacedDigit().foregroundStyle(accent)
          }
        }.buttonStyle(MomentumGlassStyle()).padding(12)
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(ink.opacity(0.98))
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: current)
  }
  private func section(_ title: String) -> some View {
    Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(uiTone.opacity(0.38))
      .padding(.leading, 12).padding(.top, 15).padding(.bottom, 5)
  }
  private func row(
    _ route: String, _ title: String, _ symbol: String, count: Int = 0, unread: Bool = false,
    projectColor: Color? = nil
  ) -> some View {
    let selected = current == route
    return Button {
      guard !selected else { return }
      selection = route
    } label: {
      HStack(spacing: 10) {
        Group {
          if let projectColor {
            RoundedRectangle(cornerRadius: 2).fill(projectColor).frame(width: 9, height: 9)
          } else {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
          }
        }.frame(width: 19).foregroundStyle(selected ? uiTone : uiTone.opacity(0.50))
        Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(
          selected ? uiTone : uiTone.opacity(0.58)
        ).lineLimit(1)
        Spacer(minLength: 4)
        if count > 0 {
          Text(String(count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        if unread {
          Circle().fill(accent).frame(width: 5, height: 5).help(L("Итоги дня обновились"))
            .accessibilityLabel(L("Новые итоги"))
        }
      }.padding(.horizontal, 11).frame(height: 32)
        .overlay(alignment: .leading) {
          if selected {
            Capsule().fill(accent).frame(width: 2, height: 18).matchedGeometryEffect(
              id: "route", in: indicator)
          }
        }.contentShape(Rectangle())
    }.buttonStyle(SidebarRoutePress()).accessibilityAddTraits(selected ? .isSelected : [])
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: selected)
  }
}
private struct SidebarRoutePress: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .modifier(MomentumHoverFeedback(enabled: true, pressed: configuration.isPressed))
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1, anchor: .leading)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: configuration.isPressed)
  }
}
// Animate a light veil rather than scaling or moving text editors and video surfaces.
private struct WorkspacePageArrival: ViewModifier {
  let route: String
  var strength = 0.35
  var duration = 0.25
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var shade = 0.0
  @State private var previous: String?
  func body(content: Content) -> some View {
    content.overlay { ink.opacity(shade).allowsHitTesting(false) }
      .task(id: route) {
        guard previous != nil, previous != route, !reduceMotion else {
          previous = route
          shade = 0
          return
        }
        previous = route
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { shade = strength }
        do {
          try await Task.sleep(for: .milliseconds(18))
          withAnimation(.easeInOut(duration: duration)) { shade = 0 }
        } catch {}
      }
  }
}
/// The only two global capture commands, on one consistent sidebar surface.
struct SidebarCommandDeck: View {
  var search: () -> Void
  var capture: () -> Void
  var body: some View {
    HStack(spacing: 7) {
      Button(action: search) {
        HStack(spacing: 7) {
          Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium))
          Text(L("Поиск")).font(.system(size: 12.5)).lineLimit(1)
          Spacer(minLength: 0)
          Text("⌘K").font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary)
        }.foregroundStyle(.secondary).padding(.horizontal, 7).frame(height: 33).contentShape(
          Rectangle())
      }
      .buttonStyle(SidebarUtilityStyle()).keyboardShortcut("k", modifiers: .command)
      .help(L("Поиск") + " · ⌘K")
      Button(action: capture) {
        Image(systemName: "square.and.pencil").font(.system(size: 15, weight: .medium))
          .foregroundStyle(.secondary).frame(width: 33, height: 33).contentShape(Rectangle())
      }
      .buttonStyle(SidebarUtilityStyle()).keyboardShortcut("n", modifiers: .command)
      .help(L("Быстрая запись") + " · ⌘N").accessibilityLabel(L("Быстрая запись"))
    }
  }
}
private struct SidebarUtilityStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    SidebarUtilityChrome(content: configuration.label, pressed: configuration.isPressed)
  }
}
private struct SidebarUtilityChrome<Content: View>: View {
  let content: Content
  let pressed: Bool
  @State private var hovered = false
  var body: some View {
    content.background(
      uiTone.opacity(pressed ? 0.085 : hovered ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 7)
    ).onHover { hovered = $0 }.animation(.easeInOut(duration: 0.18), value: hovered).animation(
      .easeOut(duration: 0.13), value: pressed)
  }
}
struct SidebarNavigationRow: View {
  let title: String
  let symbol: String
  let selected: Bool
  var count: Int = 0
  var unread: Bool = false
  var body: some View {
    HStack(spacing: 9) {
      Image(systemName: symbol).font(.system(size: 13, weight: selected ? .semibold : .regular))
        .symbolRenderingMode(.monochrome).foregroundStyle(selected ? uiTone : .secondary).frame(
          width: 18)
      Text(title).font(.system(size: 13, weight: selected ? .medium : .regular)).lineLimit(1)
      Spacer(minLength: 5)
      if count > 0 {
        Text(String(count)).font(.caption.monospacedDigit()).foregroundStyle(
          selected ? uiTone : .secondary)
      }
      if unread {
        Circle().fill(accent).frame(width: 6, height: 6).help(L("Итоги дня обновились"))
          .accessibilityLabel(L("Новые итоги"))
      }
    }.frame(minHeight: 20).padding(.leading, 4)
      .overlay(alignment: .leading) {
        Capsule().fill(selected ? accent : .clear).frame(width: 2, height: 15).offset(x: -4)
      }
      .animation(.easeInOut(duration: 0.18), value: selected)
      .modifier(MomentumHoverFeedback(enabled: true, pressed: false))
      .contentShape(Rectangle())
  }
}
struct Heading: View {
  let title: String
  var subtitle: String = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(title).font(.system(size: 31, weight: .semibold)).tracking(-0.7).lineLimit(2)
        .foregroundStyle(uiTone.opacity(0.96))
      if !subtitle.isEmpty {
        Text(subtitle).font(.system(size: 12.5)).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }.accessibilityElement(children: .combine)
  }
}
// Consistent native glass only on action controls; navigation uses restrained underlines.
struct MomentumHoverFeedback: ViewModifier {
  let enabled: Bool
  let pressed: Bool
  @State private var hovered = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func body(content: Content) -> some View {
    content.overlay {
      RoundedRectangle(cornerRadius: 8).fill(
        uiTone.opacity(enabled ? (pressed ? 0.065 : hovered ? 0.038 : 0) : 0)
      )
      .allowsHitTesting(false)
    }.onHover { hovered = $0 }
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.19), value: hovered)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: pressed)
  }
}
struct MomentumPrimaryStyle: ButtonStyle {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.isEnabled) private var enabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 12.5, weight: .semibold))
      .foregroundStyle(uiTone.opacity(enabled ? 0.96 : 0.40))
      .padding(.horizontal, 13).padding(.vertical, 8).frame(minHeight: 33)
      .background(RoundedRectangle(cornerRadius: 8).fill(.ultraThinMaterial))
      .background(
        RoundedRectangle(cornerRadius: 8).fill(
          colorScheme == .dark ? Color.black.opacity(0.55) : Color.white.opacity(0.86))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8).strokeBorder(
          LinearGradient(
            colors: [
              uiTone.opacity(enabled ? 0.27 : 0.09), uiTone.opacity(0.05), uiTone.opacity(0.11),
            ], startPoint: .topLeading, endPoint: .bottomTrailing))
      )
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
      .modifier(MomentumHoverFeedback(enabled: enabled, pressed: configuration.isPressed))
  }
}
struct MomentumGlassStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 12.5, weight: .medium))
      .foregroundStyle(uiTone.opacity(enabled ? 0.90 : 0.34))
      .padding(.horizontal, 11).padding(.vertical, 7).frame(minHeight: 32)
      .background(
        uiTone.opacity(configuration.isPressed ? 0.115 : 0.035),
        in: RoundedRectangle(cornerRadius: 8)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8).strokeBorder(
          uiTone.opacity(configuration.isPressed ? 0.18 : 0.095))
      )
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
      .opacity(enabled ? 1 : 0.72)
      .modifier(MomentumHoverFeedback(enabled: enabled, pressed: configuration.isPressed))
  }
}
// All app-owned modal surfaces share the focus timer's carbon-glass treatment.
// Fade only when content actually reaches the upper edge. No video masks or
// layout changes: AVPlayer, native text views and scroll positions stay intact.
struct MomentumScrollMetrics: Equatable {
  var offset: CGFloat = 0
  var viewport: CGFloat = 0
  var total: CGFloat = 0
  var maximum: CGFloat { max(0, total - viewport) }
  var canScroll: Bool { viewport > 0 && maximum > 2 }
  func thumbLength(track: CGFloat) -> CGFloat {
    guard canScroll, track > 0 else { return track }
    return min(track, max(30, track * viewport / total))
  }
  func thumbOffset(track: CGFloat) -> CGFloat {
    guard maximum > 0 else { return 0 }
    return max(0, track - thumbLength(track: track)) * min(1, max(0, offset / maximum))
  }
}
struct MomentumScrollEdge: ViewModifier {
  @State private var geometry = MomentumScrollMetrics()
  @State private var thumbVisible = false
  @State private var thumbHover = false
  @State private var dragStart: CGFloat?
  @State private var position = ScrollPosition()
  @State private var hideTask: Task<Void, Never>?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private func reveal() {
    guard geometry.canScroll else { return }
    hideTask?.cancel()
    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.13)) { thumbVisible = true }
    hideTask = Task {
      do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
      guard dragStart == nil, !thumbHover else { return }
      withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.29)) { thumbVisible = false }
    }
  }
  private var thumb: some View {
    GeometryReader { proxy in
      let track = max(0, proxy.size.height - 12)
      let height = geometry.thumbLength(track: track)
      let offset = geometry.thumbOffset(track: track)
      if geometry.canScroll {
        Capsule().fill(thumbHover || dragStart != nil ? accent.opacity(0.90) : uiTone.opacity(0.37))
          .frame(width: thumbHover || dragStart != nil ? 5 : 3.5, height: height)
          .frame(width: 12, height: height)
          .contentShape(Rectangle())
          .position(x: 6, y: 6 + offset + height / 2)
          .opacity(thumbVisible ? 1 : 0)
          .allowsHitTesting(thumbVisible)
          .onHover { hover in
            thumbHover = hover
            if hover { reveal() } else { reveal() }
          }
          .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { value in
              if dragStart == nil { dragStart = geometry.offset }
              reveal()
              let travel = max(1, track - height)
              let target = min(
                geometry.maximum,
                max(
                  0,
                  (dragStart ?? geometry.offset) + value.translation.height / travel
                    * geometry.maximum))
              position.scrollTo(y: target)
            }.onEnded { _ in
              dragStart = nil
              reveal()
            }
          )
          .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: thumbHover)
          .accessibilityLabel(L("Прокрутка"))
      }
    }.frame(width: 12).padding(.trailing, 2)
  }
  func body(content: Content) -> some View {
    content
      .scrollClipDisabled(false)
      .scrollIndicators(.hidden, axes: .vertical)
      .scrollBounceBehavior(.basedOnSize, axes: .vertical)
      .scrollPosition($position)
      .scrollEdgeEffectHidden(true, for: .top)
      .onScrollGeometryChange(
        for: MomentumScrollMetrics.self,
        of: { g in
          let total = g.contentSize.height + g.contentInsets.top + g.contentInsets.bottom
          let y = max(
            0, min(max(0, total - g.containerSize.height), g.contentOffset.y + g.contentInsets.top))
          // Small quantization reduces layout churn during inertial scrolling.
          return MomentumScrollMetrics(
            offset: (y / 2).rounded() * 2, viewport: g.containerSize.height, total: total)
        }
      ) { old, value in
        geometry = value
        if abs(value.offset - old.offset) > 0.5 { reveal() }
        if !value.canScroll {
          hideTask?.cancel()
          thumbVisible = false
        }
      }
      .clipped()
      .overlay(alignment: .top) {
        LinearGradient(
          stops: [
            .init(color: ink, location: 0), .init(color: ink.opacity(0.75), location: 0.22),
            .init(color: ink.opacity(0.28), location: 0.63), .init(color: .clear, location: 1),
          ], startPoint: .top, endPoint: .bottom
        )
        .frame(height: 26).opacity(min(1, geometry.offset / 30)).allowsHitTesting(false)
        .accessibilityHidden(true)
      }
      .overlay(alignment: .trailing) { thumb }
      .clipped()
      .onDisappear { hideTask?.cancel() }
  }
}
extension View { func momentumScrollEdge() -> some View { modifier(MomentumScrollEdge()) } }
struct MomentumDisclosureStyle: DisclosureGroupStyle {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func makeBody(configuration: Configuration) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
          configuration.isExpanded.toggle()
        }
      } label: {
        HStack(spacing: 10) {
          configuration.label
          Spacer(minLength: 8)
          Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary).rotationEffect(
              .degrees(configuration.isExpanded ? 180 : 0))
        }
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).padding(.horizontal, 4)
        .contentShape(Rectangle())
      }.buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false))
      if configuration.isExpanded {
        configuration.content.padding(.top, 8).transition(.opacity.combined(with: .offset(y: -4)))
      }
    }
  }
}
// AppKit's local mouse-event monitor closes only the currently active app sheet.
// It does not forward the outside click to the underlying workspace.
struct MomentumSheetOutsideDismiss: NSViewRepresentable {
  var close: () -> Void
  final class MonitorView: NSView {
    var close: () -> Void = {}
    var token: Any?
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      stop()
      if window != nil { start() }
    }
    func start() {
      token = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
        [weak self] event in
        guard let self, let sheet = self.window, let parent = sheet.sheetParent ?? sheet.parent,
          sheet.isVisible, parent.isVisible, sheet.attachedSheet == nil,
          let eventWindow = event.window, eventWindow === parent
        else { return event }
        let point = eventWindow.convertPoint(toScreen: event.locationInWindow)
        guard !sheet.frame.contains(point), parent.frame.contains(point) else { return event }
        DispatchQueue.main.async { self.close() }
        return nil
      }
    }
    func stop() {
      if let token {
        NSEvent.removeMonitor(token)
        self.token = nil
      }
    }
    deinit { stop() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }
  func makeNSView(context: Context) -> MonitorView {
    let view = MonitorView()
    view.close = close
    return view
  }
  func updateNSView(_ view: MonitorView, context: Context) { view.close = close }
  static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.stop() }
}
struct MomentumModalSurface: ViewModifier {
  @AppStorage(momentumThemeKey) private var theme = "dark"
  func body(content: Content) -> some View {
    content
      .foregroundStyle(uiTone.opacity(0.95))
      .tint(accent)
      .environment(\.colorScheme, theme == "light" ? .light : .dark)
      .disclosureGroupStyle(MomentumDisclosureStyle())
      .background(ink)
      .presentationBackground(ink)
  }
}
extension View {
  func momentumSheet<Content: View>(
    isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    sheet(isPresented: isPresented) {
      content().modifier(MomentumModalSurface()).background(
        MomentumSheetOutsideDismiss(close: { isPresented.wrappedValue = false }).frame(
          width: 0, height: 0
        ).allowsHitTesting(false))
    }
  }
  func momentumSheet<Item: Identifiable, Content: View>(
    item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> Content
  ) -> some View {
    sheet(item: item) { value in
      content(value).modifier(MomentumModalSurface()).background(
        MomentumSheetOutsideDismiss(close: { item.wrappedValue = nil }).frame(width: 0, height: 0)
          .allowsHitTesting(false))
    }
  }
  func momentumPopover<Content: View>(
    isPresented: Binding<Bool>, arrowEdge: Edge, @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    popover(isPresented: isPresented, arrowEdge: arrowEdge) {
      content().modifier(MomentumModalSurface())
    }
  }
  func momentumConfirmation(
    _ title: String, isPresented: Binding<Bool>, message: String = "", confirm: String,
    cancel: String = L("Отмена"), action: @escaping () -> Void
  ) -> some View {
    momentumSheet(isPresented: isPresented) {
      MomentumConfirmationPanel(
        title: title, message: message, confirm: confirm, cancel: cancel,
        close: { isPresented.wrappedValue = false },
        action: {
          action()
          isPresented.wrappedValue = false
        })
    }
  }
}
struct MomentumModalHeader: View {
  let title: String
  var subtitle: String = ""
  var close: (() -> Void)? = nil
  var disabled = false
  var compact = false
  var body: some View {
    VStack(alignment: .leading, spacing: compact ? 12 : 16) {
      HStack(alignment: .top, spacing: 12) {
        VStack(alignment: .leading, spacing: 6) {
          Text(title).font(.system(size: compact ? 18 : 27, weight: .semibold)).tracking(
            compact ? -0.3 : -0.6
          ).fixedSize(horizontal: false, vertical: true)
          if !subtitle.isEmpty {
            Text(subtitle).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(
              horizontal: false, vertical: true)
          }
        }
        Spacer(minLength: 8)
        if let close {
          Button(action: close) {
            Image(systemName: "xmark").font(.system(size: 12, weight: .medium))
          }.buttonStyle(MomentumGlassStyle()).keyboardShortcut(.cancelAction).accessibilityLabel(
            L("Закрыть")
          ).disabled(disabled)
        }
      }
      Line()
    }
  }
}
struct MomentumConfirmationPanel: View {
  let title: String
  let message: String
  let confirm: String
  let cancel: String
  var close: () -> Void
  var action: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      MomentumModalHeader(title: title)
      if !message.isEmpty {
        Text(message).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(
          horizontal: false, vertical: true)
      }
      HStack(spacing: 10) {
        Spacer()
        Button(cancel, action: close).buttonStyle(MomentumGlassStyle()).keyboardShortcut(
          .cancelAction)
        Button(confirm, role: .destructive, action: action).buttonStyle(MomentumDangerStyle())
      }
    }.padding(28).frame(width: 450).background(ink)
  }
}
struct MomentumDangerStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 12.5, weight: .semibold)).foregroundStyle(dangerText)
      .padding(.horizontal, 13).padding(.vertical, 8).frame(minHeight: 33)
      .background(
        Color.red.opacity(configuration.isPressed ? 0.18 : 0.065),
        in: RoundedRectangle(cornerRadius: 8)
      )
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.red.opacity(0.22)))
      .modifier(MomentumHoverFeedback(enabled: enabled, pressed: configuration.isPressed))
  }
}
struct TelegramBrandIcon: View {
  var size: CGFloat = 54
  private static let image: NSImage? = {
    if let url = Bundle.main.url(forResource: "TelegramLogo", withExtension: "png") {
      return NSImage(contentsOf: url)
    }
    #if RECAP_PREVIEW
      return NSImage(contentsOfFile: rootDir.appendingPathComponent("native/TelegramLogo.png").path)
    #else
      return nil
    #endif
  }()
  var body: some View {
    Group {
      if let logo = Self.image {
        Image(nsImage: logo).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
      } else {
        Image(systemName: "paperplane.fill").font(.system(size: size * 0.46)).foregroundStyle(
          .white
        ).frame(maxWidth: .infinity, maxHeight: .infinity).background(
          Color(hex: "229ED9"), in: Circle())
      }
    }
    .frame(width: size, height: size).accessibilityLabel("Telegram")
  }
}
struct SettingsDisclosure<Content: View>: View {
  let title: String
  @Binding var expanded: Bool
  @ViewBuilder var content: () -> Content
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { expanded.toggle() }
      } label: {
        HStack(spacing: 12) {
          Image(systemName: "slider.horizontal.3").font(.system(size: 15, weight: .medium))
            .foregroundStyle(.secondary)
          Text(title).font(.system(size: 14, weight: .medium))
          Spacer()
          Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
            .rotationEffect(.degrees(expanded ? 180 : 0)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 15).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
      }.buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false))
        .accessibilityValue(expanded ? L("Открыто") : L("Закрыто"))
      if expanded {
        Line().padding(.horizontal, 15)
        content().padding(15).transition(.opacity.combined(with: .offset(y: -4)))
      }
    }.background(surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 10)).overlay(
      RoundedRectangle(cornerRadius: 10).strokeBorder(hairline))
  }
}
// Do not let AppKit restore the previous text field as menu focus after closing.
extension Notification.Name {
  static let momentumDropdownClosed = Notification.Name("MomentumDropdownClosed")
}
@MainActor enum MomentumDropdownFocus {
  static func prepare() {
    if let window = NSApp.keyWindow, window.firstResponder is NSTextView {
      window.makeFirstResponder(nil)
    }
  }
  static func finish() {
    NotificationCenter.default.post(name: .momentumDropdownClosed, object: nil)
  }
}
// Consistent custom selection menu, with full-size hit areas and animated content.
struct MomentumDropdown<Value: Hashable>: View {
  let title: String
  @Binding var selection: Value
  let items: [(Value, String)]
  var showsLabel = false
  var compact = false
  @State private var open = false
  @FocusState private var anchorFocused: Bool
  private func showMenu() {
    if open {
      open = false
      return
    }
    MomentumDropdownFocus.prepare()
    anchorFocused = true
    DispatchQueue.main.async {
      withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.21)) { open = true }
    }
  }
  private func restoreAnchor() {
    MomentumDropdownFocus.finish()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
      if !open {
        MomentumDropdownFocus.finish()
        anchorFocused = true
      }
    }
  }
  @Environment(\.isEnabled) private var enabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var chosen: String { items.first(where: { $0.0 == selection })?.1 ?? "—" }
  var body: some View {
    HStack(spacing: 8) {
      if showsLabel {
        Text(title).font(.system(size: 12.5)).foregroundStyle(.secondary)
        Spacer(minLength: 6)
      }
      Button {
        showMenu()
      } label: {
        HStack(spacing: 9) {
          Text(chosen).font(.system(size: compact ? 12 : 13, weight: .medium)).lineLimit(1)
            .truncationMode(.tail)
          Spacer(minLength: 5)
          Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.secondary).rotationEffect(.degrees(open ? 180 : 0))
        }.padding(.horizontal, 10).frame(minWidth: compact ? 85 : 115, minHeight: compact ? 31 : 35)
          .contentShape(Rectangle())
          .background(
            open ? uiTone.opacity(0.075) : uiTone.opacity(0.035),
            in: RoundedRectangle(cornerRadius: 7)
          )
          .overlay(alignment: .bottom) {
            Rectangle().fill(open ? accent : .clear).frame(height: 1.5).padding(.horizontal, 8)
          }
      }.buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: enabled, pressed: false))
        .focusable().focusEffectDisabled().focused($anchorFocused)
        .accessibilityLabel(title).accessibilityValue(chosen).disabled(items.isEmpty)
        .onChange(of: open) { _, visible in if !visible { restoreAnchor() } }
        .momentumPopover(isPresented: $open, arrowEdge: .bottom) {
          MomentumDropdownPanel(
            title: title, selection: selection, items: items,
            choose: { value in
              selection = value
              open = false
            }, close: { open = false })
        }
    }
  }
}
struct MomentumDropdownPanel<Value: Hashable>: View {
  let title: String
  let selection: Value
  let items: [(Value, String)]
  var choose: (Value) -> Void
  var close: () -> Void
  @State private var appeared = false
  @State private var index = 0
  @FocusState private var keyboardFocus: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        Spacer()
        Button(action: close) {
          Image(systemName: "xmark").font(.system(size: 10, weight: .medium)).frame(
            width: 24, height: 24
          ).contentShape(Rectangle())
        }.buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel(L("Закрыть"))
      }
      Line()
      ScrollViewReader { proxy in
        ScrollView {
          VStack(spacing: 3) {
            ForEach(Array(items.enumerated()), id: \.element.0) { i, item in
              Button {
                choose(item.0)
              } label: {
                HStack(spacing: 10) {
                  Text(item.1).font(
                    .system(size: 13, weight: item.0 == selection ? .medium : .regular)
                  ).lineLimit(2)
                  Spacer(minLength: 8)
                  if item.0 == selection {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
                      .foregroundStyle(accent)
                  }
                }
                .padding(.horizontal, 10).frame(
                  maxWidth: .infinity, minHeight: 36, alignment: .leading
                )
                .background(
                  index == i ? uiTone.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 6)
                )
                .overlay(alignment: .leading) {
                  Capsule().fill(item.0 == selection ? accent : .clear).frame(width: 2).padding(
                    .vertical, 7)
                }
                .contentShape(Rectangle())
              }.buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false))
                .accessibilityAddTraits(item.0 == selection ? .isSelected : []).id(i)
            }
          }
        }.frame(height: min(275, max(37, CGFloat(items.count) * 39)))
          .momentumScrollEdge()
          .onChange(of: index) { _, i in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
              proxy.scrollTo(i, anchor: .center)
            }
          }
      }
    }.padding(13).frame(width: 245).background(ink)
      .opacity(appeared ? 1 : 0).offset(y: appeared ? 0 : -5)
      .focusable().focusEffectDisabled().focused($keyboardFocus)
      .onAppear {
        index = items.firstIndex(where: { $0.0 == selection }) ?? 0
        keyboardFocus = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { appeared = true }
      }
      .onKeyPress(.downArrow) {
        index = min(max(0, items.count - 1), index + 1)
        return .handled
      }
      .onKeyPress(.upArrow) {
        index = max(0, index - 1)
        return .handled
      }
      .onKeyPress(.return) {
        if items.indices.contains(index) { choose(items[index].0) }
        return .handled
      }
      .onKeyPress(.escape) {
        close()
        return .handled
      }
  }
}
struct MomentumWeekStrip: View {
  let week: [Date]
  let selected: String
  let hasTasks: (Date) -> Bool
  var select: (Date) -> Void
  var move: (Int) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private func arrow(_ delta: Int) -> some View {
    Button {
      move(delta)
    } label: {
      Image(systemName: delta < 0 ? "chevron.left" : "chevron.right").font(
        .system(size: 13, weight: .medium)
      ).foregroundStyle(.secondary).frame(width: 32, height: 53).contentShape(Rectangle())
    }
    .buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false)).help(
      delta < 0
        ? helpCopy("Предыдущая неделя", "Previous week") : helpCopy("Следующая неделя", "Next week")
    ).accessibilityLabel(
      delta < 0
        ? helpCopy("Предыдущая неделя", "Previous week") : helpCopy("Следующая неделя", "Next week")
    )
  }
  var body: some View {
    HStack(spacing: 3) {
      arrow(-1)
      ForEach(week, id: \.self) { d in
        let current = dayString(d) == selected
        Button {
          select(d)
        } label: {
          VStack(spacing: 5) {
            Text(ruDate(d, "EEE")).font(.caption).foregroundStyle(.secondary)
            Text(ruDate(d, "d")).font(.system(size: 19, weight: .semibold, design: .rounded))
            Circle().fill(hasTasks(d) ? accent : .clear).frame(width: 4, height: 4)
            Capsule().fill(current ? accent : .clear).frame(height: 2).padding(.horizontal, 10)
          }
          .padding(.vertical, 5).frame(maxWidth: .infinity, minHeight: 60).contentShape(Rectangle())
        }.buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false))
          .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: current)
          .accessibilityLabel(ruDate(d, "EEEE, d MMMM")).accessibilityAddTraits(
            current ? .isSelected : [])
      }
      arrow(1)
    }
  }
}
struct MomentumCylinderEdge: ViewModifier {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func body(content: Content) -> some View {
    let reduced = reduceMotion
    return content.visualEffect { effect, geometry in
      let frame = geometry.frame(in: .scrollView(axis: .vertical))
      let reach: CGFloat = 34
      let raw: CGFloat =
        reduced ? 0 : max(0, min(1, (reach - frame.minY) / max(1, frame.height + reach)))
      let amount = raw * raw * (3 - 2 * raw)
      return effect.scaleEffect(x: 1 - amount * 0.065, y: 1 - amount * 0.40, anchor: .bottom)
        .offset(y: amount * 1.5)
        .opacity(1 - Double(amount) * 0.36)
    }
  }
}
extension View { func momentumCylinderEdge() -> some View { modifier(MomentumCylinderEdge()) } }
struct MomentumTabButton: View {
  let title: String
  let selected: Bool
  var compact = false
  var indicator: Namespace.ID? = nil
  var action: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var hovered = false
  var body: some View {
    Button(action: action) {
      VStack(alignment: .leading, spacing: compact ? 6 : 9) {
        Text(title).font(.system(size: compact ? 12 : 14, weight: .semibold))
          .foregroundStyle(selected || hovered ? uiTone : muted)
          .lineLimit(1).fixedSize(horizontal: true, vertical: false)
        Color.clear.frame(height: 2).overlay {
          if selected {
            if let indicator {
              Capsule().fill(accent).matchedGeometryEffect(id: "tab-indicator", in: indicator)
            } else {
              Capsule().fill(accent)
            }
          }
        }
      }.fixedSize(horizontal: true, vertical: false).padding(.vertical, 4).contentShape(Rectangle())
    }.buttonStyle(.plain).onHover { hovered = $0 }
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: selected)
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: hovered)
      .accessibilityAddTraits(selected ? .isSelected : [])
  }
}
// Wrap tabs at honest intrinsic widths, rather than clipping the final tab.
struct MomentumTabsLayout: Layout {
  var spacing: CGFloat
  private func arrange(_ proposal: ProposedViewSize, _ subviews: Subviews) -> (
    CGSize, [(CGPoint, CGSize)]
  ) {
    let maxWidth = proposal.width ?? CGFloat.greatestFiniteMagnitude
    var x: CGFloat = 0
    var y: CGFloat = 0
    var rowHeight: CGFloat = 0
    var width: CGFloat = 0
    var items: [(CGPoint, CGSize)] = []
    for item in subviews {
      let size = item.sizeThatFits(.unspecified)
      if x > 0 && x + size.width > maxWidth {
        x = 0
        y += rowHeight + 8
        rowHeight = 0
      }
      items.append((CGPoint(x: x, y: y), size))
      width = max(width, x + size.width)
      x += size.width + spacing
      rowHeight = max(rowHeight, size.height)
    }
    return (CGSize(width: width, height: y + rowHeight), items)
  }
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    arrange(proposal, subviews).0
  }
  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    let items = arrange(ProposedViewSize(width: bounds.width, height: nil), subviews).1
    for (i, item) in items.enumerated() {
      subviews[i].place(
        at: CGPoint(x: bounds.minX + item.0.x, y: bounds.minY + item.0.y), anchor: .topLeading,
        proposal: ProposedViewSize(item.1))
    }
  }
}
struct MomentumTabs<Value: Hashable>: View {
  @Binding var selection: Value
  let items: [(Value, String)]
  var compact = false
  @Namespace private var slidingIndicator
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    MomentumTabsLayout(spacing: compact ? 17 : 24) {
      ForEach(items, id: \.0) { item in
        MomentumTabButton(
          title: item.1, selected: selection == item.0, compact: compact,
          indicator: slidingIndicator
        ) { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { selection = item.0 } }
      }
    }.frame(maxWidth: .infinity, alignment: .leading).animation(
      reduceMotion ? nil : .easeInOut(duration: 0.25), value: selection)
  }
}
struct WorkspaceSearchField: View {
  let prompt: String
  @Binding var text: String
  @FocusState private var focused: Bool
  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(
        focused ? accent : .secondary)
      TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 12.5)).focused(
        $focused)
      if !text.isEmpty {
        Button {
          text = ""
          focused = true
        } label: {
          Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain).help(L("Очистить поиск"))
      }
    }.padding(.horizontal, 10).frame(height: 33)
      .background(uiTone.opacity(0.035), in: RoundedRectangle(cornerRadius: 7))
      .overlay(
        RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? accent.opacity(0.65) : hairline)
      )
      .accessibilityLabel(prompt)
      .onReceive(NotificationCenter.default.publisher(for: .momentumDropdownClosed)) { _ in
        if focused { focused = false }
      }
  }
}
struct EmptyWorkspace: View {
  let title: String
  let symbol: String
  let detail: String
  var body: some View {
    VStack(spacing: 11) {
      Image(systemName: symbol).font(.system(size: 30, weight: .light)).foregroundStyle(
        accent.opacity(0.75)
      )
      .frame(width: 58, height: 58).background(
        uiTone.opacity(0.035), in: RoundedRectangle(cornerRadius: 14)
      )
      .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(hairline))
      Text(title).font(.system(size: 19, weight: .medium)).foregroundStyle(uiTone.opacity(0.92))
      Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(
        .center
      ).frame(maxWidth: 320)
    }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
      .accessibilityElement(children: .combine)
  }
}
struct Line: View { var body: some View { Rectangle().fill(hairline).frame(height: 1) } }
struct EntryRow: View {
  @ObservedObject var store: Store
  let entry: Entry
  var onEdit: () -> Void
  @State private var hovered = false
  var body: some View {
    HStack(spacing: 11) {
      if entry.kind == "task" {
        Button {
          store.toggle(entry)
        } label: {
          Image(systemName: entry.done ? "checkmark.circle.fill" : "circle").font(
            .system(size: 20, weight: .light)
          ).foregroundStyle(entry.done ? accent : muted)
        }.buttonStyle(.plain).help(entry.done ? L("Вернуть") : L("Выполнить"))
      } else {
        Image(systemName: glyph(entry.kind)).foregroundStyle(.secondary).frame(width: 20)
      }
      Button(action: onEdit) {
        VStack(alignment: .leading, spacing: 4) {
          Text(entry.title).font(.system(size: 14, weight: .semibold)).strikethrough(entry.done)
            .foregroundStyle(entry.done ? muted : .primary).lineLimit(2)
          HStack(spacing: 8) {
            if let p = store.project(entry.project) {
              HStack(spacing: 4) {
                Circle().fill(Color(hex: p.color)).frame(width: 6, height: 6)
                Text(p.name)
              }
            }
            if let due = entry.due { Text(ruDate(parseDay(due), "d MMM")) }
            if let id = entry.recurrenceId,
              store.snapshot?.recurringTasks?.contains(where: { $0.id == id && $0.active }) == true
            {
              Image(systemName: "repeat").foregroundStyle(accent).help(
                momentumIsEnglish() ? "Repeats daily" : "Повторяется каждый день")
            }
            if entry.source == "telegram" { Label("Telegram", systemImage: "paperplane") }
            if let refs = entry.attachments, !refs.isEmpty {
              Label("\(refs.count)", systemImage: "paperclip")
            }
          }.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
      }.buttonStyle(.plain)
      if entry.kind == "task" {
        PriorityMenu(
          value: entry.priorityRank,
          changed: { rank in
            Task { _ = await store.mutate("entries/" + entry.id, "PATCH", ["priority": rank]) }
          })
      }
      Button(action: onEdit) {
        Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 27, height: 27)
      }.buttonStyle(.plain).help(L("Открыть запись"))
    }.padding(.vertical, 9).padding(.horizontal, 7).background(
      hovered ? uiTone.opacity(0.036) : .clear, in: RoundedRectangle(cornerRadius: 7)
    ).onHover { hovered = $0 }.momentumCylinderEdge()
  }
}
struct TodayScreen: View {
  @ObservedObject var store: Store
  let s: Snapshot
  var new: (EntryRequest) -> Void
  var play: (String) -> Clip?
  var beginFocus: (String?) -> Void
  var openRecap: () -> Void
  var openProgress: () -> Void
  var experimentsEnabled = false
  @State var selected: Date = Date()
  @State var offset = 0
  @State var text = ""
  @State var inlineClip: Clip?
  @State private var addingTask = false
  @State private var pendingMotivation = false
  @StateObject private var motivationPlayback = MotivationPlayback()
  @AppStorage("momentum.x.profile.v1") private var xProfileData = Data()
  @AppStorage(MomentumXLocalProfile.storageKey) private var localXHandle = ""
  private var displayNickname: String {
    MomentumXAPIMode.enabled
      ? MomentumXOAuth.greetingName(profileData: xProfileData)
      : MomentumXLocalProfile.greeting(localXHandle)
  }
  var todayHeading: String {
    WelcomeGreeting.nickname(displayNickname).isEmpty
      ? L("Сегодня")
      : WelcomeGreeting.title(
        hour: WelcomeGreeting.localHour(.now), nickname: displayNickname,
        english: momentumIsEnglish())
  }
  var day: String { dayString(selected) }
  var planned: [Entry] {
    WelcomePlan.openTasks(in: s.entries, day: day, includeOverdue: day == s.today).sorted(
      by: entryOrder)
  }
  var done: [Entry] {
    s.entries.filter { $0.kind == "task" && String($0.completed?.prefix(10) ?? "") == day }
  }
  var undated: [Entry] {
    s.entries.filter { $0.kind == "task" && !$0.done && ($0.due?.isEmpty ?? true) }.sorted(
      by: entryOrder)
  }
  var nextMove: Entry? { planned.first ?? (day == s.today ? undated.first : nil) }
  var totalForDay: Int { planned.count + done.count }
  var week: [Date] {
    var c = Calendar(identifier: .gregorian)
    c.firstWeekday = 2
    let d = c.dateInterval(of: .weekOfYear, for: parseDay(s.today))?.start ?? parseDay(s.today)
    return (0..<7).compactMap { c.date(byAdding: .day, value: $0 + offset * 7, to: d) }
  }
  var body: some View {
    GeometryReader { geo in
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
              VStack(alignment: .leading, spacing: 5) {
                Text(L("Сегодня")).font(.system(size: 34, weight: .semibold)).tracking(-1.1)
                Text(ruDate(parseDay(s.today), "EEEE, d MMMM")).font(.subheadline).foregroundStyle(
                  .secondary)
              }
              Spacer()
              newTaskButton
            }
            Line()
          }
          let columns = geo.size.width > 820
          if columns {
            HStack(alignment: .top, spacing: 30) {
              VStack(alignment: .leading, spacing: 24) {
                nextAction.momentumCylinderEdge()
                planner
                if experimentsEnabled { territoryPanel.momentumCylinderEdge() }
              }.frame(maxWidth: .infinity)
              side.frame(width: min(460, geo.size.width * 0.38))
            }
          } else {
            VStack(alignment: .leading, spacing: 22) {
              nextAction.momentumCylinderEdge()
              planner
              side
              if experimentsEnabled { territoryPanel.momentumCylinderEdge() }
            }
          }
        }.padding(geo.size.width < 730 ? 22 : 36).frame(maxWidth: 1390).frame(maxWidth: .infinity)
      }.momentumScrollEdge()
    }.onAppear { selected = parseDay(s.today) }.onDisappear {
      pendingMotivation = false
      motivationPlayback.stop()
    }
    .onChange(of: store.focusPreparedClip?.id) { _, id in
      if pendingMotivation, id != nil { requestMotivation() }
    }
    .onChange(of: store.focusRenderError) { _, error in
      if error != nil { pendingMotivation = false }
    }
  }
  private var motivationPreviewQuote: String {
    let phrase = store.peekFocus()?.quote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return phrase.isEmpty ? (s.dailyQuote ?? "One day or day one.") : phrase
  }
  var newTaskButton: some View {
    Button {
      new(EntryRequest(kind: "task", due: day))
    } label: {
      Label(L("Новая задача"), systemImage: "plus")
    }.buttonStyle(MomentumPrimaryStyle()).fixedSize()
  }
  var nextAction: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 8) {
        Text(L("СЛЕДУЮЩИЙ ШАГ")).font(.system(size: 10, weight: .semibold)).tracking(1.3)
          .foregroundStyle(.secondary)
        Spacer()
        if let e = nextMove { PriorityMark(value: e.priorityRank) }
      }
      if let e = nextMove {
        Button {
          new(EntryRequest(entry: e))
        } label: {
          Text(e.title).font(.system(size: 25, weight: .semibold)).tracking(-0.7).lineLimit(3)
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(.plain)
        if e.due == nil {
          Text(L("Без срока · можно начать сейчас")).font(.caption).foregroundStyle(.secondary)
        }
        HStack(spacing: 10) {
          Button {
            beginFocus(e.id)
          } label: {
            Label(L("Начать фокус"), systemImage: "play.fill")
          }.buttonStyle(MomentumPrimaryStyle())
          Button {
            new(EntryRequest(entry: e))
          } label: {
            Label(L("Открыть задачу"), systemImage: "arrow.up.right")
          }.buttonStyle(MomentumGlassStyle())
        }
      } else {
        Text(done.isEmpty ? L("Начни с одного действия.") : L("Ты выполнил план.")).font(
          .system(size: 25, weight: .semibold)
        ).tracking(-0.7)
        Text(
          done.isEmpty
            ? L("Добавь задачу или запусти короткую сессию.")
            : L("Зафиксируй результат или возьми следующий шаг.")
        ).font(.subheadline).foregroundStyle(.secondary)
        HStack(spacing: 10) {
          Button {
            new(EntryRequest(kind: "task", due: day))
          } label: {
            Label(L("Новая задача"), systemImage: "plus")
          }.buttonStyle(MomentumPrimaryStyle())
          Button {
            if done.isEmpty { beginFocus(nil) } else { openRecap() }
          } label: {
            Label(
              done.isEmpty ? L("Начать фокус") : L("Открыть итоги"),
              systemImage: done.isEmpty ? "timer" : "arrow.up.right")
          }.buttonStyle(MomentumGlassStyle())
        }
      }
      Line()
      HStack {
        Text(LT("{0} выполнено · {1} осталось", [String(done.count), String(planned.count)])).font(
          .caption
        ).foregroundStyle(.secondary)
        Spacer()
        if totalForDay > 0 {
          Text("\(Int(Double(done.count)/Double(totalForDay)*100))%").font(
            .caption.monospacedDigit()
          ).foregroundStyle(accent)
        }
      }
      ProgressView(value: Double(done.count), total: Double(max(1, totalForDay))).tint(accent)
    }.padding(18).background(surface.opacity(0.83), in: RoundedRectangle(cornerRadius: 11)).overlay(
      RoundedRectangle(cornerRadius: 11).strokeBorder(hairline))
  }
  var planner: some View {
    VStack(alignment: .leading, spacing: 16) {
      MomentumWeekStrip(
        week: week, selected: day,
        hasTasks: { d in s.entries.contains { !$0.done && $0.due == dayString(d) } },
        select: { selected = $0 },
        move: { delta in
          offset += delta
          selected =
            Calendar.current.date(byAdding: .day, value: delta * 7, to: selected) ?? selected
        }
      ).momentumCylinderEdge()
      Line()
      HStack {
        Text(day == s.today ? L("План на день") : ruDate(selected, "d MMMM")).font(
          .title3.weight(.semibold))
        Spacer()
        Text(LT("{0} осталось", ["\(planned.count)"])).font(.caption).foregroundStyle(.secondary)
      }
      if planned.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          Text(L("Свободный план")).font(.title3.weight(.medium))
          Text(L("Добавь первую задачу на этот день.")).font(.subheadline).foregroundStyle(
            .secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 18)
      }
      ForEach(planned) { e in
        EntryRow(store: store, entry: e, onEdit: { new(EntryRequest(entry: e)) })
        Line()
      }
      HStack(alignment: .center, spacing: 10) {
        Image(systemName: "plus").foregroundStyle(.secondary)
        TextField(L("Добавить задачу…"), text: $text).textFieldStyle(.plain).onSubmit { add() }
        Button {
          add()
        } label: {
          Image(systemName: "arrow.up.circle.fill").font(.title2)
        }.buttonStyle(.plain).foregroundStyle(text.isEmpty || addingTask ? muted : uiTone).disabled(
          text.isEmpty || addingTask)
      }.padding(11).background(surface, in: RoundedRectangle(cornerRadius: 11)).overlay(
        RoundedRectangle(cornerRadius: 11).stroke(hairline))
      if day == s.today && !undated.isEmpty {
        HStack {
          Text(L("Без срока")).font(.headline)
          Spacer()
          Text(String(undated.count)).font(.caption).foregroundStyle(.secondary)
        }
        ForEach(undated.prefix(5)) { e in
          EntryRow(store: store, entry: e, onEdit: { new(EntryRequest(entry: e)) })
          Line()
        }
      }
      if !done.isEmpty {
        Text(L("Выполнено")).font(.headline).padding(.top, 13)
        ForEach(done) { e in
          EntryRow(store: store, entry: e, onEdit: { new(EntryRequest(entry: e)) })
          Line()
        }
      }
      let inbox = s.entries.filter { $0.kind == "inbox" }
      if !inbox.isEmpty {
        Text(L("Входящие")).font(.headline).padding(.top, 17)
        ForEach(inbox.prefix(4)) { e in
          EntryRow(store: store, entry: e, onEdit: { new(EntryRequest(entry: e)) })
          Line()
        }
      }
    }
  }
  func add() {
    let t = text
    let selectedDay = day
    guard !addingTask, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    addingTask = true
    Task {
      defer { addingTask = false }
      if await store.addTask(t, selectedDay), text == t { text = "" }
    }
  }
  private func requestMotivation() {
    if let clip = store.readyFocus(excluding: inlineClip?.id) {
      pendingMotivation = false
      inlineClip = clip
      motivationPlayback.load(clip)
      store.replenishFocus()
    } else {
      pendingMotivation = true
      store.prewarmFocus(force: true)
      if store.focusRenderError != nil, !store.focusRenderBusy { pendingMotivation = false }
    }
  }
  private func dismissMotivation() {
    pendingMotivation = false
    motivationPlayback.stop()
    inlineClip = nil
  }
  var side: some View {
    VStack(alignment: .leading, spacing: 18) {
      Group {
        if let clip = inlineClip {
          VStack(spacing: 0) {
            ZStack {
              MotivationMovieSurface(player: motivationPlayback.player)
              if let phrase = clip.quote, !phrase.isEmpty {
                MotivationQuoteOverlay(phrase: phrase).allowsHitTesting(false)
              }
            }.aspectRatio(16 / 9, contentMode: .fit)
            HStack {
              Text(L("Мотивация")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
              Spacer()
              Button {
                motivationPlayback.toggle()
              } label: {
                Image(systemName: motivationPlayback.paused ? "play.fill" : "pause.fill")
              }.buttonStyle(.plain).help(
                motivationPlayback.paused ? L("Продолжить фон") : L("Приостановить фон"))
              Button {
                requestMotivation()
              } label: {
                if pendingMotivation && store.focusRenderBusy {
                  ProgressView().controlSize(.mini)
                } else {
                  Image(systemName: "forward.end")
                }
              }.buttonStyle(.plain).disabled(
                store.focusRenderBusy && store.peekFocus(excluding: clip.id) == nil
              ).help(L("Следующий эдит"))
              Button {
                dismissMotivation()
              } label: {
                Image(systemName: "xmark")
              }.buttonStyle(.plain).help(L("Закрыть видео"))
            }.padding(11).background(surface)
          }.clipShape(RoundedRectangle(cornerRadius: 15)).id(clip.id)
        } else {
          ZStack(alignment: .bottomLeading) {
            GeometryReader { g in
              if let img = NSImage(contentsOf: rootDir.appendingPathComponent("web/hero.jpg")) {
                Image(nsImage: img).resizable().scaledToFill().frame(
                  width: g.size.width, height: g.size.height
                ).clipped()
              } else {
                Color.black
              }
            }
            LinearGradient(
              colors: [.clear, .black.opacity(0.88)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
              Text("MOMENTUM").font(.system(size: 9, weight: .semibold)).tracking(2.0)
                .foregroundStyle(.white.opacity(0.8))
              Text(motivationPreviewQuote).font(.system(size: 28, weight: .semibold)).tracking(-0.9)
                .lineLimit(3).minimumScaleFactor(0.66).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.white).contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: motivationPreviewQuote)
              Button {
                requestMotivation()
              } label: {
                if !s.media.contains(where: { $0.theme == "focus" }) && store.focusRenderBusy {
                  HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(momentumIsEnglish() ? "Preparing first edit…" : "Готовлю первый эдит…")
                  }
                } else {
                  Label(L("Получить заряд"), systemImage: "play.fill").font(.subheadline)
                }
              }.buttonStyle(MomentumGlassStyle()).disabled(
                !s.media.contains(where: { $0.theme == "focus" }) && store.focusRenderBusy)
            }.padding(20)
          }.aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 15))
            .environment(\.colorScheme, .dark)
        }
      }
      if pendingMotivation || store.peekFocus(excluding: inlineClip?.id) == nil,
        let error = store.focusRenderError
      {
        Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(
          .orange
        ).fixedSize(horizontal: false, vertical: true)
      }
      if inlineClip != nil {
        Button {
          dismissMotivation()
          beginFocus(nextMove?.id)
        } label: {
          Label(L("К работе"), systemImage: "arrow.right").frame(maxWidth: .infinity)
        }.buttonStyle(MomentumPrimaryStyle())
      }
      Line()
      HStack {
        Text(L("Итоги дня")).font(.headline)
        Spacer()
      }
      HStack(alignment: .top, spacing: 22) {
        metric("\(s.stats.done)", L("выполнено"))
        metric(timeLabel(s.stats.seconds), L("в фокусе"))
      }
      ProgressView(value: Double(s.stats.plannedDone), total: Double(max(1, s.stats.planned))).tint(
        accent)
      Text(LT("{0} / {1} по плану", ["\(s.stats.plannedDone)", "\(s.stats.planned)"])).font(
        .caption
      ).foregroundStyle(.secondary)
      Button(action: openRecap) { Label(L("Открыть итоги"), systemImage: "arrow.right") }
        .buttonStyle(MomentumGlassStyle()).controlSize(.small)
      Line()
      Text(L("Неделя")).font(.headline)
      Chart(s.stats.history) { d in
        LineMark(x: .value(L("День"), parseDay(d.date)), y: .value(L("Сделано"), d.count))
          .foregroundStyle(accent).symbol(.circle)
      }
      .chartXAxis {
        AxisMarks(values: .stride(by: .day)) { _ in
          AxisValueLabel(format: .dateTime.weekday(.abbreviated))
        }
      }.chartYAxis { AxisMarks(position: .leading) }.frame(height: 112)
    }
  }
  var territoryPanel: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        VStack(alignment: .leading, spacing: 4) {
          Text(L("Твоя территория")).font(.title3.weight(.semibold))
          Text(L("Каждая задача расширяет карту.")).font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Button(action: openProgress) { Label(L("Открыть"), systemImage: "arrow.up.right") }
          .buttonStyle(MomentumGlassStyle())
      }
      TerritoryMini(s: s).frame(maxWidth: 540).frame(maxWidth: .infinity)
    }.padding(18).background(surface.opacity(0.72), in: RoundedRectangle(cornerRadius: 11)).overlay(
      RoundedRectangle(cornerRadius: 11).strokeBorder(hairline))
  }
  func metric(_ value: String, _ caption: String) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(value).font(.system(size: 27, weight: .semibold, design: .default)).monospacedDigit()
      Text(caption).font(.caption).foregroundStyle(.secondary)
    }
  }
}
struct EntriesScreen: View {
  @ObservedObject var store: Store
  let s: Snapshot
  let mode: String
  var new: (EntryRequest) -> Void
  var edit: (Entry) -> Void
  var projectEdit: (Project) -> Void
  var versionOpen: (Project) -> Void
  @State var filter = "all"
  @State var query = ""
  @State var projectFilter = "all"
  @State var sourceFilter = "all"
  @State var versionFilter = "all"
  var project: Project? { s.projects.first { $0.id == mode } }
  var title: String {
    project?.name ?? [
      "tasks": L("Задачи"), "inbox": L("Входящие"), "ideas": L("Идеи"), "notes": L("Заметки"),
    ][mode] ?? L("Записи")
  }
  var items: [Entry] {
    let k = ["tasks": "task", "ideas": "idea", "notes": "note", "inbox": "inbox"][mode]
    return s.entries.filter { e in
      let scope = project != nil ? e.project == project?.id : e.kind == k
      let match =
        filter == "all"
        || (filter == "active"
          ? !e.done
          : filter == "done"
            ? e.done
            : filter == "telegram"
              ? e.source == "telegram"
              : filter == "desktop" ? e.source == "desktop" : e.kind == filter)
      let pm =
        projectFilter == "all"
        || (projectFilter == "personal" ? e.project == nil : e.project == projectFilter)
      let sm = sourceFilter == "all" || e.source == sourceFilter
      let vm =
        versionFilter == "all"
        || (versionFilter == "unassigned" ? e.versionId == nil : e.versionId == versionFilter)
      return scope && match && pm && sm && vm
        && (query.isEmpty
          || ("\(e.title) \(e.body) \(e.original)").localizedCaseInsensitiveContains(query))
    }.sorted(by: entryOrder)
  }
  var versions: [ProjectVersion] {
    (s.versions ?? []).filter { $0.projectId == project?.id }.reversed()
  }
  var body: some View {
    GeometryReader { geo in
      ScrollView {
        VStack(alignment: .leading, spacing: 19) {
          HStack {
            Heading(
              title: title,
              subtitle: mode == "tasks"
                ? LT("{0} записей · по приоритету", ["\(items.count)"])
                : LT("{0} записей", ["\(items.count)"]))
            Spacer()
            if let p = project {
              Button {
                versionOpen(p)
              } label: {
                Label(L("Версии"), systemImage: "tag")
              }.buttonStyle(MomentumGlassStyle())
              Button {
                projectEdit(p)
              } label: {
                Image(systemName: "slider.horizontal.3")
              }.buttonStyle(MomentumGlassStyle())
            }
            Button {
              new(
                EntryRequest(
                  kind: mode == "ideas"
                    ? "idea" : mode == "notes" ? "note" : mode == "inbox" ? "inbox" : "task",
                  project: project?.id))
            } label: {
              Label(L("Добавить"), systemImage: "plus")
            }.buttonStyle(MomentumPrimaryStyle())
          }
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
              filters
              Spacer()
              WorkspaceSearchField(prompt: L("Фильтр записей"), text: $query).frame(width: 205)
            }
            VStack(alignment: .leading, spacing: 10) {
              ScrollView(.horizontal, showsIndicators: false) { filters }
              WorkspaceSearchField(prompt: L("Фильтр записей"), text: $query)
            }
          }
          Line()
          if items.isEmpty && (project == nil || versions.isEmpty || versionFilter == "unassigned")
          {
            EmptyWorkspace(
              title: L("Нет записей"), symbol: "tray",
              detail: L("Добавь новую запись или измени фильтр.")
            ).frame(minHeight: max(250, geo.size.height - 220))
          }
          if project != nil && !versions.isEmpty {
            ForEach(versions.filter { versionFilter == "all" || versionFilter == $0.id }) { v in
              HStack {
                Image(systemName: "tag").foregroundStyle(accent)
                Text(v.label).font(.title3.weight(.semibold))
                if !v.title.isEmpty { Text(v.title).foregroundStyle(.secondary).lineLimit(1) }
                if project?.activeVersion == v.id {
                  Text(L("Активная")).font(.caption2.weight(.medium)).padding(.horizontal, 7)
                    .padding(.vertical, 4).background(accent.opacity(0.13), in: Capsule())
                    .foregroundStyle(accent)
                }
                Spacer()
                Button {
                  new(EntryRequest(kind: "idea", project: project?.id, version: v.id))
                } label: {
                  Image(systemName: "plus").help(L("Добавить в ") + v.label)
                }.buttonStyle(.plain)
              }
              let group = items.filter { $0.versionId == v.id }
              if group.isEmpty {
                Text(L("В этой версии пока нет записей.")).font(.caption).foregroundStyle(
                  .secondary
                ).padding(.vertical, 8)
              } else {
                ForEach(group) { e in
                  EntryRow(store: store, entry: e, onEdit: { edit(e) })
                  Line()
                }
              }
            }
            let unassigned = items.filter { $0.versionId == nil }
            if !unassigned.isEmpty && (versionFilter == "all" || versionFilter == "unassigned") {
              Text(L("Без версии")).font(.headline).padding(.top, 10)
              ForEach(unassigned) { e in
                EntryRow(store: store, entry: e, onEdit: { edit(e) })
                Line()
              }
            }
          } else {
            ForEach(items) { e in
              EntryRow(store: store, entry: e, onEdit: { edit(e) })
              Line()
            }
          }
          if mode == "tasks", !(s.recurringTasks ?? []).isEmpty {
            DisclosureGroup(momentumIsEnglish() ? "Repeat history" : "История повторений") {
              RecurringTasksPanel(store: store, snapshot: s).padding(.top, 8)
            }.font(.subheadline).foregroundStyle(.secondary).padding(.top, 8)
          }
        }.padding(geo.size.width < 720 ? 22 : 36).frame(maxWidth: 1380).frame(maxWidth: .infinity)
      }.momentumScrollEdge()
    }.onChange(of: mode) { _, _ in
      filter = "all"
      query = ""
      projectFilter = "all"
      sourceFilter = "all"
      versionFilter = "all"
    }
  }
  var filters: some View {
    HStack(spacing: 12) {
      if project != nil || mode == "tasks" {
        MomentumTabs(
          selection: $filter,
          items: project != nil
            ? [
              ("all", L("Все")), ("task", L("Задачи")), ("idea", L("Идеи")), ("note", L("Заметки")),
            ] : [("all", L("Все")), ("active", L("Активные")), ("done", L("Выполнено"))],
          compact: true
        ).fixedSize(horizontal: true, vertical: false)
      }
      if project == nil {
        MomentumDropdown(
          title: L("Проект"), selection: $projectFilter,
          items: [("all", L("Все проекты")), ("personal", L("Без проекта"))]
            + s.projects.map { ($0.id, $0.name) }, compact: true
        ).frame(maxWidth: 175)
      }
      MomentumDropdown(
        title: L("Источник"), selection: $sourceFilter,
        items: [
          ("all", L("Все источники")), ("telegram", "Telegram"), ("desktop", L("Приложение")),
        ], compact: true
      ).frame(maxWidth: 145)
      if project != nil && !versions.isEmpty {
        MomentumDropdown(
          title: L("Версия"), selection: $versionFilter,
          items: [("all", L("Все версии")), ("unassigned", L("Без версии"))]
            + versions.map { ($0.id, $0.label) }, compact: true
        ).frame(maxWidth: 135)
      }
      if filter != "all" || projectFilter != "all" || sourceFilter != "all"
        || versionFilter != "all" || !query.isEmpty
      {
        Button {
          filter = "all"
          projectFilter = "all"
          sourceFilter = "all"
          versionFilter = "all"
          query = ""
        } label: {
          Image(systemName: "arrow.counterclockwise").font(.system(size: 12, weight: .medium))
        }
        .buttonStyle(MomentumGlassStyle()).help(L("Сбросить фильтры"))
      }
    }
  }
}
struct SearchPalette: View {
  @ObservedObject var store: Store
  var select: (Entry) -> Void
  var nav: (String) -> Void
  @Environment(\.dismiss) var dismiss
  @State var query = ""
  @State var selected = 0
  @FocusState var field: Bool
  var entries: [Entry] {
    (store.snapshot?.entries ?? []).filter { e in
      query.isEmpty
        || ("\(e.title) \(e.body) \(e.original) \(store.project(e.project)?.name ?? "")")
          .localizedCaseInsensitiveContains(query)
    }
  }
  var matchedProjects: [Project] {
    (store.snapshot?.projects ?? []).filter {
      query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
    }
  }
  var results: [SearchResult] {
    Array(matchedProjects.prefix(5).map { .project($0) } + entries.prefix(12).map { .entry($0) })
  }
  enum SearchResult: Identifiable {
    case project(Project)
    case entry(Entry)
    var id: String {
      switch self {
      case .project(let p): return p.id
      case .entry(let e): return e.id
      }
    }
    var title: String {
      switch self {
      case .project(let p): return p.name
      case .entry(let e): return e.title
      }
    }
    var detail: String {
      switch self {
      case .project: return L("Проект")
      case .entry(let e): return label(e.kind)
      }
    }
    var image: String {
      switch self {
      case .project: return "folder"
      case .entry(let e): return glyph(e.kind)
      }
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .medium))
          .foregroundStyle(field ? accent : .secondary)
        TextField(L("Найти запись или проект"), text: $query).textFieldStyle(.plain)
          .font(.system(size: 18, weight: .medium)).focused($field).onSubmit { activate(selected) }
        if !query.isEmpty {
          Button {
            query = ""
            field = true
          } label: {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
          }.buttonStyle(.plain).help(L("Очистить поиск"))
        }
        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark").font(.system(size: 12, weight: .medium))
        }.buttonStyle(MomentumGlassStyle()).keyboardShortcut(.cancelAction).accessibilityLabel(
          L("Закрыть"))
      }.padding(14).background(uiTone.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
        .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 12)
      HStack {
        Text(
          query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (momentumIsEnglish() ? "RECENT / PROJECTS" : "НЕДАВНЕЕ И ПРОЕКТЫ")
            : (momentumIsEnglish() ? "RESULTS" : "РЕЗУЛЬТАТЫ")
        )
        .font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(.secondary)
        Spacer()
        Text(String(results.count)).font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
      }.padding(.horizontal, 22).padding(.bottom, 8)
      if results.isEmpty {
        EmptyWorkspace(
          title: query.isEmpty ? L("Поиск готов") : L("Ничего не найдено"),
          symbol: "magnifyingglass",
          detail: query.isEmpty
            ? L("Введите название задачи, идеи или проекта.") : L("Попробуй другое слово.")
        ).frame(height: 145)
      } else {
        ScrollView {
          VStack(spacing: 3) {
            ForEach(Array(results.enumerated()), id: \.element.id) { i, r in
              Button {
                activate(i)
              } label: {
                HStack(spacing: 12) {
                  Image(systemName: r.image).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(i == selected ? accent : .secondary).frame(width: 24)
                  VStack(alignment: .leading, spacing: 3) {
                    Text(r.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(r.detail).font(.caption).foregroundStyle(.secondary)
                  }
                  Spacer()
                  if i == selected {
                    Image(systemName: "return").font(.system(size: 12, weight: .medium))
                      .foregroundStyle(accent)
                  }
                }.padding(.horizontal, 10).padding(.vertical, 8).frame(
                  maxWidth: .infinity, alignment: .leading
                )
                .background(
                  i == selected ? uiTone.opacity(0.055) : .clear,
                  in: RoundedRectangle(cornerRadius: 7)
                )
                .overlay(alignment: .leading) {
                  Capsule().fill(i == selected ? accent : .clear).frame(width: 2).padding(
                    .vertical, 7)
                }
                .contentShape(Rectangle())
              }.buttonStyle(.plain)
            }
          }.padding(.horizontal, 13).padding(.bottom, 9)
        }.momentumScrollEdge().frame(maxHeight: 340)
      }
      Line()
      HStack(spacing: 14) {
        Label(L("Выбрать"), systemImage: "arrow.up.arrow.down")
        Label(L("Открыть"), systemImage: "return").foregroundStyle(accent)
        Spacer()
        Text(L("ESC · закрыть"))
      }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 18).padding(.vertical, 13)
    }.frame(width: 570).background(ink).onAppear { field = true }.onChange(of: query) { _, _ in
      selected = 0
    }
    .onKeyPress(.downArrow) {
      selected = min(max(0, results.count - 1), selected + 1)
      return .handled
    }
    .onKeyPress(.upArrow) {
      selected = max(0, selected - 1)
      return .handled
    }
  }
  func activate(_ i: Int) {
    guard results.indices.contains(i) else { return }
    switch results[i] {
    case .entry(let e): select(e)
    case .project(let p): nav(p.id)
    }
  }
}
func filePayload(_ url: URL) throws -> [String: Any] {
  let granted = url.startAccessingSecurityScopedResource()
  defer { if granted { url.stopAccessingSecurityScopedResource() } }
  let data = try Data(contentsOf: url)
  guard data.count <= 80 * 1024 * 1024 else {
    throw APIError(message: L("Максимальный размер файла — 80 МБ"))
  }
  return [
    "name": url.lastPathComponent,
    "type": UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
      ?? "application/octet-stream", "data": data.base64EncodedString(),
  ]
}
struct CaptureTriggerGuide: View {
  let projects: [Project]
  var insert: ((String) -> Void)? = nil
  var copyExample: ((String) -> Void)? = nil
  @State private var selected = "task"
  @State private var projectID = ""
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private func tr(_ ru: String, _ en: String) -> String { momentumIsEnglish() ? en : ru }
  private struct Rule: Identifiable {
    let id: String
    let symbol: String
    let name: String
    let keywords: String
    let example: String
    let prefix: String
  }
  private var rules: [Rule] {
    [
      Rule(
        id: "task", symbol: "checkmark.circle", name: tr("Задача", "Task"),
        keywords: tr("сегодня · завтра · задача · надо · сделать", "today · tomorrow · task"),
        example: tr("Сегодня подготовить доклад", "Today prepare a report"),
        prefix: tr("Сегодня ", "Today ")),
      Rule(
        id: "idea", symbol: "lightbulb", name: tr("Идея", "Idea"),
        keywords: tr("идея · предложение", "idea · ideas"),
        example: tr("Идея: новый раздел", "Idea: new section"), prefix: tr("Идея: ", "Idea: ")),
      Rule(
        id: "note", symbol: "note.text", name: tr("Заметка", "Note"),
        keywords: tr("заметка · запомни · навсегда", "note"),
        example: tr("Заметка: полезная ссылка", "Note: useful link"),
        prefix: tr("Заметка: ", "Note: ")),
      Rule(
        id: "shopping", symbol: "cart", name: tr("Покупки", "Shopping"),
        keywords: tr("список покупок", "список покупок"), example: "Список покупок: молоко, хлеб",
        prefix: "Список покупок: "),
      Rule(
        id: "calendar", symbol: "calendar", name: tr("Календарь", "Calendar"),
        keywords: "календарь · в календарь", example: "Календарь: завтра в 15:00 тренировка",
        prefix: "Календарь: "),
      Rule(
        id: "reminder", symbol: "bell", name: tr("Напомнить", "Reminder"),
        keywords: "напомни · напоминание", example: "Напомни завтра в 9:00 позвонить",
        prefix: "Напомни "),
      Rule(
        id: "priority", symbol: "flag", name: tr("Приоритет", "Priority"),
        keywords: tr("приоритет 1–5 · срочно · #p5", "priority 1–5 · #p5"),
        example: tr("Задача: проверить UI, приоритет 4", "Task: check UI, priority 4"),
        prefix: tr("Задача: ", "Task: ")),
      Rule(
        id: "version", symbol: "tag", name: tr("Версия", "Version"),
        keywords: tr("название проекта + версия: номер", "project name + version: number"),
        example: tr(
          "Идея для Momentum версия: 0.9.42 — обновить UI",
          "Idea for Momentum version: 0.9.42 — update UI"), prefix: tr("Идея для ", "Idea for ")),
    ]
  }
  private var active: Rule { rules.first(where: { $0.id == selected }) ?? rules[0] }
  private var project: Project? { projects.first { $0.id == projectID } }
  private var destination: String {
    switch selected {
    case "task", "priority": return tr("Задачи", "Tasks")
    case "idea": return tr("Идеи", "Ideas")
    case "note", "shopping": return tr("Заметки", "Notes")
    case "calendar": return tr("Календарь", "Calendar")
    case "reminder": return tr("Напоминания", "Reminders")
    default: return tr("Выбранная версия проекта", "Selected project version")
    }
  }
  private var exampleText: String {
    guard let project else { return active.example }
    if selected == "idea" {
      return tr("Идея для ", "Idea for ") + project.name + tr(": новый экран", ": new screen")
    }
    if selected == "task" {
      return tr("Сегодня ", "Today ") + project.name + tr(": проверить задачу", ": check task")
    }
    if selected == "note" {
      return tr("Заметка ", "Note ") + project.name + tr(": план релиза", ": release plan")
    }
    if selected == "version" {
      return tr("Идея для ", "Idea for ") + project.name
        + tr(" версия: 0.9.42 — обновить UI", " version: 0.9.42 — update UI")
    }
    return active.example
  }
  private var insertText: String {
    if let p = project {
      if selected == "version" {
        return tr("Идея для ", "Idea for ") + p.name + tr(" версия: ", " version: ")
      }
      if ["task", "idea", "note", "priority"].contains(selected) {
        return active.prefix + p.name + " — "
      }
    }
    return active.prefix
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 4), spacing: 5)
      {
        ForEach(rules) { rule in
          Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { selected = rule.id }
          } label: {
            VStack(spacing: 6) {
              Image(systemName: rule.symbol).font(.system(size: 15, weight: .medium))
              Text(rule.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            .foregroundStyle(selected == rule.id ? uiTone : .secondary).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
              selected == rule.id ? uiTone.opacity(0.06) : .clear,
              in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay(alignment: .bottom) {
              Rectangle().fill(selected == rule.id ? accent : .clear).frame(width: 26, height: 2)
            }.contentShape(Rectangle())
          }.buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false))
        }
      }
      Line()
      VStack(alignment: .leading, spacing: 10) {
        Text(tr("Слова, которые распознаёт Momentum", "Words Momentum recognizes")).font(.caption)
          .foregroundStyle(muted)
        Text(active.keywords).font(.system(size: 13, weight: .medium)).fixedSize(
          horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 6) {
          Text(tr("НАПИШИ ИЛИ СКАЖИ", "SAY OR TYPE")).font(.system(size: 10, weight: .medium))
            .tracking(0.7).foregroundStyle(muted)
          HStack(alignment: .center, spacing: 8) {
            Text(exampleText).font(.system(size: 14, weight: .medium)).textSelection(.enabled)
              .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let insert {
              Button(tr("Вставить", "Insert")) { insert(insertText) }.buttonStyle(
                MomentumGlassStyle())
            } else if let copyExample {
              Button {
                copyExample(exampleText)
              } label: {
                Image(systemName: "document.on.document")
              }.buttonStyle(MomentumGlassStyle()).help(tr("Скопировать пример", "Copy example"))
            }
          }
          Line()
          HStack {
            Image(systemName: "arrow.turn.down.right").foregroundStyle(accent)
            Text(tr("Попадёт в: ", "Goes to: ") + destination).font(
              .system(size: 12, weight: .medium))
            Spacer()
            Image(systemName: "checkmark.circle").foregroundStyle(accent)
          }
        }.padding(12).background(surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
        if selected == "version" {
          Text(
            tr(
              "Укажи название уже созданной версии. Если Momentum её не найдёт, запись попадёт во входящие.",
              "Use the label of an existing version. Unknown versions go to the inbox.")
          ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
      }.id(selected).transition(.opacity)
      if !projects.isEmpty && ["task", "idea", "note", "priority", "version"].contains(selected) {
        HStack {
          MomentumDropdown(
            title: tr("Проект", "Project"), selection: $projectID,
            items: [("", tr("Без проекта", "No project"))] + projects.map { ($0.id, $0.name) },
            compact: true)
          Spacer(minLength: 5)
        }
        if let p = project, let a = p.aliases, !a.isEmpty {
          Text(tr("Также распознаёт: ", "Also recognizes: ") + a).font(.caption).foregroundStyle(
            .secondary)
        }
      }
      Text(
        tr(
          "Нет триггера → Входящие. Несколько записей разделяй «;».",
          "No trigger → Inbox. Separate multiple captures with «;».")
      ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }.padding(12)
  }
}
struct CaptureEditor: View {
  @ObservedObject var store: Store
  @Environment(\.dismiss) var dismiss
  @State var text = ""
  @State var file: URL?
  @State var picking = false
  @State var working = false
  @State private var inlineError: String?
  @State private var showTriggers = false
  @FocusState private var field: Bool
  private var empty: Bool {
    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && file == nil
  }
  private func tr(_ ru: String, _ en: String) -> String { momentumIsEnglish() ? en : ru }
  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      MomentumModalHeader(
        title: L("Быстрая запись"),
        subtitle: tr(
          "Запиши мысль — Momentum сам её распределит.",
          "Capture a thought — Momentum will sort it for you."), close: { dismiss() },
        disabled: working)
      ZStack(alignment: .topLeading) {
        if text.isEmpty {
          Text(L("Сегодня сделать…, идея для проекта…, заметка…")).font(.system(size: 15))
            .foregroundStyle(.tertiary).padding(.leading, 15).padding(.top, 13).allowsHitTesting(
              false)
        }
        TextEditor(text: $text).scrollContentBackground(.hidden).font(.system(size: 15)).focused(
          $field
        ).padding(8).frame(minHeight: 162)
      }.background(uiTone.opacity(0.022), in: RoundedRectangle(cornerRadius: 10))
      HStack(spacing: 7) {
        ForEach(
          [
            (tr("Задача", "Task"), tr("Сегодня ", "Today "), "checkmark.circle"),
            (tr("Идея", "Idea"), tr("Идея: ", "Idea: "), "lightbulb"),
            (tr("Заметка", "Note"), tr("Заметка: ", "Note: "), "note.text"),
          ], id: \.0
        ) { item in
          Button {
            insertPrefix(item.1)
          } label: {
            Label(item.0, systemImage: item.2).font(.system(size: 11.5, weight: .medium)).padding(
              .horizontal, 7
            ).frame(height: 30).contentShape(Rectangle())
          }.buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false))
        }
        Spacer(minLength: 0)
        Button {
          showTriggers.toggle()
        } label: {
          Label(tr("Триггеры", "Triggers"), systemImage: "questionmark.circle").font(
            .system(size: 12, weight: .medium)
          ).foregroundStyle(.secondary).padding(7).contentShape(Rectangle())
        }.buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false))
          .momentumPopover(isPresented: $showTriggers, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
              MomentumModalHeader(
                title: tr("Автосортировка", "Automatic routing"), close: { showTriggers = false },
                compact: true)
              CaptureTriggerGuide(
                projects: store.snapshot?.projects ?? [],
                insert: { prefix in
                  insertPrefix(prefix)
                  showTriggers = false
                })
            }.padding(18).frame(width: 440)
          }
      }
      if let f = file {
        HStack(spacing: 9) {
          Image(systemName: "paperclip").foregroundStyle(accent)
          Text(f.lastPathComponent).font(.subheadline).lineLimit(1).truncationMode(.middle)
          Spacer()
          Button {
            file = nil
          } label: {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
          }.buttonStyle(.plain).help(L("Убрать"))
        }.padding(10).background(uiTone.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
      }
      if let inlineError {
        Text(inlineError).font(.caption).foregroundStyle(.orange).fixedSize(
          horizontal: false, vertical: true)
      }
      Line()
      HStack(spacing: 10) {
        Button {
          picking = true
        } label: {
          Label(L("Вложение"), systemImage: "paperclip")
        }.buttonStyle(MomentumGlassStyle()).disabled(working)
        Spacer()
        if working { ProgressView().controlSize(.small) }
        Button {
          save()
        } label: {
          Label(L("Сохранить"), systemImage: "arrow.right")
        }.buttonStyle(MomentumPrimaryStyle()).keyboardShortcut(.defaultAction).disabled(
          working || empty)
      }
    }.padding(28).frame(width: 520).background(ink).onAppear { field = true }
      .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { r in
        switch r {
        case .success(let u):
          file = u
          inlineError = nil
        case .failure(let e): inlineError = e.localizedDescription
        }
      }
  }
  private func insertPrefix(_ prefix: String) {
    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      text = prefix
    } else {
      text = text.trimmingCharacters(in: .whitespacesAndNewlines) + "; " + prefix
    }
    field = true
  }
  func save() {
    guard !working && !empty else { return }
    working = true
    inlineError = nil
    Task {
      defer { working = false }
      var d: [String: Any] = ["text": text]
      do {
        if let f = file { d["file"] = try filePayload(f) }
        _ = try await store.request("capture", method: "POST", data: d)
        await store.refresh()
        dismiss()
      } catch { inlineError = momentumServerText(error.localizedDescription) }
    }
  }
}
struct ProjectEditor: View {
  @ObservedObject var store: Store
  let project: Project?
  @Environment(\.dismiss) var dismiss
  @State var name = ""
  @State var color = "#a8bbab"
  @State var aliases = ""
  let colors = ["#a8bbab", "#c0a3b8", "#a0b7d5", "#dfb18a", "#d6cb8d", "#bcbfc4"]
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      MomentumModalHeader(
        title: project == nil ? L("Новый проект") : L("Настроить проект"), close: { dismiss() })
      TextField(L("Название"), text: $name).textFieldStyle(.roundedBorder)
      TextField(L("Псевдонимы через запятую (например THB, мод)"), text: $aliases).textFieldStyle(
        .roundedBorder)
      Text(L("По этим словам Telegram автоматически найдёт проект.")).font(.caption)
        .foregroundStyle(.secondary)
      HStack(spacing: 13) {
        ForEach(colors, id: \.self) { c in
          Button {
            color = c
          } label: {
            Circle().fill(Color(hex: c)).frame(width: 30, height: 30).overlay {
              if c == color { Circle().stroke(uiTone, lineWidth: 2).padding(-3) }
            }
          }.buttonStyle(.plain)
        }
      }
      HStack {
        Spacer()
        Button(L("Отмена")) { dismiss() }.buttonStyle(MomentumGlassStyle()).keyboardShortcut(
          .cancelAction)
        Button(L("Сохранить")) {
          Task {
            if await store.mutate(
              project.map { "projects/" + $0.id } ?? "projects", project == nil ? "POST" : "PATCH",
              ["name": name, "color": color, "aliases": aliases])
            {
              dismiss()
            }
          }
        }.buttonStyle(MomentumPrimaryStyle()).keyboardShortcut(.defaultAction).disabled(
          name.isEmpty)
      }
    }.padding(28).frame(width: 460).onAppear {
      name = project?.name ?? ""
      color = project?.color ?? "#a8bbab"
      aliases = project?.aliases ?? ""
    }
  }
}
// A single long-lived playback owner for the Today motivation card. SwiftUI's
// polling and layout changes may rebuild a surface, not the queue or its clock.
@MainActor final class MotivationPlayback: ObservableObject {
  let player = AVQueuePlayer()
  private var looper: AVPlayerLooper?
  private var current: String?
  @Published private(set) var paused = true
  func load(_ clip: Clip) {
    if current == clip.id {
      if paused { toggle() }
      return
    }
    stop()
    player.automaticallyWaitsToMinimizeStalling = true
    looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: clipPlaybackURL(clip)))
    current = clip.id
    paused = false
    player.play()
  }
  func toggle() {
    guard current != nil else { return }
    paused.toggle()
    if paused { player.pause() } else { player.play() }
  }
  func stop() {
    player.pause()
    looper?.disableLooping()
    player.removeAllItems()
    looper = nil
    current = nil
    paused = true
  }
}
/// Native typography stays outside the decoded MP4 and survives player loops.
/// A clip's own metadata determines its phrase even while the next clip renders.
struct MotivationQuoteOverlay: View {
  let phrase: String
  var body: some View {
    GeometryReader { g in
      Text(phrase)
        .font(.system(size: min(25, max(13, g.size.width * 0.046)), weight: .semibold))
        .tracking(-0.2).foregroundStyle(.white)
        .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.75)
        .shadow(color: .black.opacity(0.85), radius: 3, x: 0, y: 1)
        .frame(maxWidth: g.size.width * 0.90)
        .position(x: g.size.width / 2, y: g.size.height * 0.55)
    }.accessibilityLabel(phrase)
  }
}
struct MotivationMovieSurface: NSViewRepresentable {
  let player: AVQueuePlayer
  func makeNSView(context: Context) -> RecapVideoView {
    let v = RecapVideoView(frame: .zero)
    v.videoLayer.videoGravity = .resizeAspect
    v.videoLayer.backgroundColor = NSColor.black.cgColor
    v.videoLayer.player = player
    return v
  }
  func updateNSView(_ v: RecapVideoView, context: Context) {
    if v.videoLayer.player !== player { v.videoLayer.player = player }
  }
  static func dismantleNSView(_ v: RecapVideoView, coordinator: ()) { v.videoLayer.player = nil }
}
struct PlayerRepresentable: NSViewRepresentable {
  let player: AVPlayer
  func makeNSView(context: Context) -> AVPlayerView {
    let v = AVPlayerView()
    v.player = player
    v.controlsStyle = .floating
    v.showsFullScreenToggleButton = false
    v.videoGravity = .resizeAspect
    return v
  }
  func updateNSView(_ v: AVPlayerView, context: Context) {
    if v.player !== player { v.player = player }
  }
}
struct InlineClip: View {
  let clip: Clip
  @State private var player: AVPlayer?
  var body: some View {
    ZStack {
      Color.black
      if let player { PlayerRepresentable(player: player) } else { ProgressView() }
    }
    .task(id: clip.id) {
      player?.pause()
      let p = AVPlayer(url: clipPlaybackURL(clip))
      player = p
      p.play()
    }
    .onDisappear {
      player?.pause()
      player = nil
    }
  }
}
struct PlayerScreen: View {
  let item: Clip
  let recap: Bool
  let stats: Statistics?
  var close: () -> Void
  var body: some View {
    GeometryReader { geo in
      VStack(alignment: .leading, spacing: 18) {
        HStack {
          Button(action: close) { Label(L("Назад"), systemImage: "chevron.left") }.buttonStyle(
            MomentumGlassStyle()
          ).keyboardShortcut(.cancelAction)
          Spacer()
          Text(recap ? L("Итоги дня") : L("Библиотека")).font(.caption).foregroundStyle(.secondary)
        }
        Text(item.displayName).font(.system(size: 30, weight: .semibold)).lineLimit(2)
        InlineClip(clip: item).aspectRatio(16 / 9, contentMode: .fit)
          .frame(maxWidth: min(geo.size.width - 48, max(300, (geo.size.height - 130) * 16 / 9)))
          .clipShape(RoundedRectangle(cornerRadius: 14))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }.padding(24).frame(maxWidth: 1700, maxHeight: .infinity, alignment: .top).frame(
        maxWidth: .infinity)
    }
  }
}
struct ClipPoster: View {
  let clip: Clip
  @State var poster: NSImage?
  var body: some View {
    ZStack {
      Color(white: 0.06)
      if let poster {
        Image(nsImage: poster).resizable().scaledToFill()
      } else {
        Image(systemName: "film").font(.system(size: 30, weight: .light)).foregroundStyle(
          .secondary)
      }
    }.aspectRatio(16 / 9, contentMode: .fit).clipped().task(id: clip.id) {
      let generator = AVAssetImageGenerator(asset: AVURLAsset(url: pathURL("media/" + clip.path)))
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: 720, height: 405)
      if let result = try? await generator.image(at: CMTime(seconds: 2.0, preferredTimescale: 600))
      {
        poster = NSImage(cgImage: result.image, size: .zero)
      }
    }
  }
}
struct ClipTile: View {
  let clip: Clip
  var play: () -> Void
  var onDelete: () -> Void
  var locked = false
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Button(action: play) {
        ZStack(alignment: .bottomTrailing) {
          if locked {
            Color(white: 0.065).aspectRatio(16 / 9, contentMode: .fit)
          } else {
            ClipPoster(clip: clip)
          }
          Image(systemName: locked ? "lock.fill" : "play.fill").font(
            .system(size: 15, weight: .semibold)
          ).padding(12).background(.ultraThinMaterial, in: Circle()).overlay(
            Circle().strokeBorder(.white.opacity(0.20))
          ).padding(11)
        }.clipShape(RoundedRectangle(cornerRadius: 13))
      }.buttonStyle(.plain).disabled(locked)
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 4) {
          Text(clip.displayName).font(.headline).lineLimit(1)
          Text(clip.theme == "recap" ? L("Итоги дня") : L("Мотивация")).font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Menu {
          Button(L("Смотреть"), action: play).disabled(locked)
          Button(L("Убрать из библиотеки"), role: .destructive, action: onDelete)
        } label: {
          Image(systemName: "ellipsis").foregroundStyle(.secondary)
        }.menuStyle(.borderlessButton).frame(width: 24)
      }
    }
  }
}
struct MomentumScreen: View {
  @ObservedObject var store: Store
  let s: Snapshot
  var showSourceTools = false
  var body: some View {
    GeometryReader { geo in
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          Heading(title: L("Музыка"))
          MusicLibrary(
            store: store, tracks: s.musicTracks ?? [], footageCount: s.footageCount ?? 0,
            showSources: showSourceTools)
        }.padding(geo.size.width < 720 ? 22 : 36).frame(maxWidth: 1200).frame(maxWidth: .infinity)
      }.momentumScrollEdge()
    }
  }
}
struct ImportVideo: View {
  @ObservedObject var store: Store
  @Environment(\.dismiss) var dismiss
  @State var file: URL?
  @State var theme = "focus"
  @State var picking = false
  @State var busy = false
  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      MomentumModalHeader(title: L("Добавить эдит"), close: { dismiss() }, disabled: busy)
      Button {
        picking = true
      } label: {
        Label(file?.lastPathComponent ?? L("Выбрать видео"), systemImage: "film").lineLimit(1)
      }.buttonStyle(MomentumGlassStyle())
      MomentumDropdown(
        title: L("Назначение"), selection: $theme,
        items: [("focus", L("Мотивация")), ("recap", L("Итоги дня"))], showsLabel: true)
      HStack {
        Spacer()
        Button(L("Отмена")) { dismiss() }.buttonStyle(MomentumGlassStyle()).keyboardShortcut(
          .cancelAction)
        Button(L("Импортировать")) { upload() }.buttonStyle(MomentumPrimaryStyle()).disabled(
          file == nil || busy)
      }
    }.padding(28).frame(width: 460).fileImporter(
      isPresented: $picking, allowedContentTypes: [.movie]
    ) { r in if case .success(let u) = r { file = u } }
  }
  func upload() {
    guard let f = file else { return }
    busy = true
    Task {
      defer { busy = false }
      do {
        var d = try filePayload(f)
        d["theme"] = theme
        if await store.mutate("media", "POST", d) { dismiss() }
      } catch { store.error = error.localizedDescription }
    }
  }
}
struct FocusScreen: View {
  @ObservedObject var store: Store
  @ObservedObject var clock: FocusClock
  @Environment(\.dismiss) var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State var minutes = 25
  @State var resetConfirm = false
  @State private var saving = false
  var idle: Bool { clock.used == 0 && clock.value.began == nil }
  var running: Bool { clock.value.began != nil }
  var progress: Double { min(1, max(0, Double(clock.used) / Double(max(1, clock.value.total)))) }
  var durationText: String {
    let seconds = max(0, clock.remaining)
    return seconds >= 3600
      ? String(format: "%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
      : String(format: "%02d:%02d", seconds / 60, seconds % 60)
  }
  var stateTitle: String {
    clock.remaining == 0
      ? L("Сессия завершена")
      : running ? L("В фокусе") : clock.used > 0 ? L("Пауза") : L("Готов к работе")
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      MomentumModalHeader(
        title: L("Фокус"),
        subtitle: store.snapshot?.entries.first(where: { $0.id == clock.value.target })?.title
          ?? "", close: { dismiss() })
      VStack(spacing: 17) {
        HStack(spacing: 6) {
          Circle().fill(running ? accent : muted.opacity(0.5)).frame(width: 6, height: 6)
          Text(stateTitle.uppercased()).font(.system(size: 11, weight: .medium)).tracking(1.4)
            .foregroundStyle(running ? accent : muted)
        }
        Text(durationText).font(.system(size: 72, weight: .medium, design: .default))
          .monospacedDigit().tracking(-3.0)
          .lineLimit(1).minimumScaleFactor(0.6)
          .contentTransition(.numericText(countsDown: true)).animation(
            reduceMotion ? nil : .easeOut(duration: 0.22), value: clock.remaining
          )
          .frame(maxWidth: .infinity, minHeight: 91)
          .accessibilityLabel(stateTitle + " " + durationText)
        ZStack(alignment: .leading) {
          Capsule().fill(uiTone.opacity(0.07))
          GeometryReader { geo in
            Capsule().fill(accent.opacity(0.9)).frame(width: geo.size.width * progress)
              .animation(reduceMotion ? nil : .linear(duration: 0.4), value: progress)
          }
        }.frame(height: 3).accessibilityLabel(helpCopy("Прогресс", "Progress")).accessibilityValue(
          String(Int(progress * 100)) + "%")
        HStack {
          Text(helpCopy("Прошло", "Elapsed") + " " + mediaTime(Double(clock.used))).foregroundStyle(
            .secondary)
          Spacer()
          Text(String(Int(progress * 100)) + "%").foregroundStyle(accent)
        }.font(.system(size: 12, weight: .medium, design: .monospaced))
      }.padding(.horizontal, 4).padding(.vertical, 8)
      Line()
      VStack(alignment: .leading, spacing: 13) {
        HStack {
          Text(L("Длительность")).font(.system(size: 13, weight: .medium)).foregroundStyle(muted)
          Spacer()
          HStack(spacing: 8) {
            TextField(L("Минуты"), value: $minutes, format: .number).textFieldStyle(.plain)
              .multilineTextAlignment(.trailing).font(
                .system(size: 14, weight: .semibold, design: .monospaced)
              ).frame(width: 38)
            Text(L("мин")).foregroundStyle(.secondary).font(.system(size: 12))
            Stepper("", value: $minutes, in: 1...240).labelsHidden().controlSize(.small)
          }.padding(.horizontal, 9).padding(.vertical, 6).background(
            surface, in: RoundedRectangle(cornerRadius: 7)
          ).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(hairline)).disabled(!idle)
        }
        HStack(alignment: .center) {
          MomentumTabs(
            selection: $minutes, items: [(15, "15"), (25, "25"), (50, "50"), (90, "90")],
            compact: true
          ).disabled(!idle).opacity(idle ? 1 : 0.42)
          Spacer(minLength: 8)
          Button {
            resetConfirm = true
          } label: {
            Image(systemName: "arrow.counterclockwise")
            Text(L("Сбросить таймер"))
          }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary).disabled(idle)
        }
      }
      HStack(spacing: 10) {
        Button {
          if idle { clock.reset(max(1, min(240, minutes)), target: clock.value.target) }
          clock.toggle()
        } label: {
          Label(
            running ? L("Пауза") : clock.used > 0 ? helpCopy("Продолжить", "Resume") : L("Начать"),
            systemImage: running ? "pause.fill" : "play.fill"
          )
          .frame(maxWidth: .infinity)
        }.buttonStyle(MomentumPrimaryStyle()).disabled(
          clock.remaining == 0 && clock.used > 0 || saving)
        Button(saving ? L("Сохранение…") : L("Сохранить сессию")) {
          guard !saving, clock.used > 0 else { return }
          if running { clock.toggle() }
          saving = true
          let elapsed = clock.used
          let target = clock.value.target
          Task {
            defer { saving = false }
            if await store.mutate(
              "sessions", "POST", ["seconds": elapsed, "entry": target as Any? ?? NSNull()])
            {
              clock.reset(25)
              dismiss()
            }
          }
        }.buttonStyle(MomentumGlassStyle()).disabled(clock.used == 0 || saving)
      }
    }
    .padding(32).frame(width: 520).background(ink)
    .onAppear { minutes = clock.value.total / 60 }
    .onChange(of: minutes) { _, v in
      if idle && (1...240).contains(v) && clock.value.total != v * 60 {
        clock.reset(v, target: clock.value.target)
      }
    }
    .momentumConfirmation(
      L("Сбросить текущую сессию?"), isPresented: $resetConfirm, confirm: L("Сбросить")
    ) { clock.reset(max(1, min(240, minutes)), target: clock.value.target) }
  }
}
struct RoutingSettingsPanel: View {
  @ObservedObject var store: Store
  var close: () -> Void
  @State private var section = "rules"
  @State private var editing: Project?
  @State private var copied = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private func tr(_ ru: String, _ en: String) -> String { momentumIsEnglish() ? en : ru }
  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      MomentumModalHeader(
        title: tr("Автосортировка", "Automatic routing"),
        subtitle: tr(
          "Одинаковые правила для Telegram и быстрой записи. Просто говори или пиши.",
          "The same rules for Telegram and Quick Capture. Just speak or type."), close: close)
      MomentumTabs(
        selection: $section,
        items: [
          ("rules", tr("Как пользоваться", "How to use")),
          ("projects", tr("Триггеры проектов", "Project triggers")),
        ])
      ScrollView {
        if section == "rules" {
          VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
              Image(systemName: "1.circle").foregroundStyle(accent)
              VStack(alignment: .leading, spacing: 4) {
                Text(tr("Назови тип записи", "Name the type")).font(
                  .system(size: 14, weight: .medium))
                Text(
                  tr(
                    "Например, «идея», «сегодня» или «заметка». Слэш-команда не нужна.",
                    "For example, idea, today or note. No slash command needed.")
                ).font(.caption).foregroundStyle(.secondary).fixedSize(
                  horizontal: false, vertical: true)
              }
            }
            HStack(alignment: .top, spacing: 10) {
              Image(systemName: "2.circle").foregroundStyle(accent)
              VStack(alignment: .leading, spacing: 4) {
                Text(tr("Добавь проект или срок, если нужно", "Add project or date if needed"))
                  .font(.system(size: 14, weight: .medium))
                Text(
                  tr(
                    "Название проекта или его псевдоним направляет запись туда. Слова «сегодня» и «завтра» задают срок.",
                    "A project name or alias routes the record. Today and tomorrow set its due date."
                  )
                ).font(.caption).foregroundStyle(.secondary).fixedSize(
                  horizontal: false, vertical: true)
              }
            }
            Line()
            CaptureTriggerGuide(
              projects: store.snapshot?.projects ?? [],
              copyExample: { example in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(example, forType: .string)
                copied = true
              })
            if copied {
              Label(tr("Пример скопирован", "Example copied"), systemImage: "checkmark.circle")
                .font(.caption).foregroundStyle(accent)
            }
          }.padding(.trailing, 4).transaction { if reduceMotion { $0.disablesAnimations = true } }
        } else {
          VStack(alignment: .leading, spacing: 14) {
            Text(
              tr(
                "Триггер проекта — это его название или выбранное тобой короткое слово. Например: «мод», «THB». Используй его прямо в голосовом или текстовом сообщении.",
                "A project trigger is its name or a short alias you choose. Use it directly in a voice or text message."
              )
            ).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(
              horizontal: false, vertical: true)
            ForEach(store.snapshot?.projects ?? []) { p in
              Button {
                editing = p
              } label: {
                HStack(spacing: 12) {
                  RoundedRectangle(cornerRadius: 4).fill(Color(hex: p.color)).frame(
                    width: 12, height: 12)
                  VStack(alignment: .leading, spacing: 5) {
                    Text(p.name).font(.system(size: 14, weight: .medium))
                    Text(
                      (p.aliases ?? "").isEmpty
                        ? tr("Псевдонимы не заданы", "No aliases yet") : (p.aliases ?? "")
                    ).font(.caption).foregroundStyle(.secondary).fixedSize(
                      horizontal: false, vertical: true)
                  }
                  Spacer()
                  Image(systemName: "pencil").foregroundStyle(.secondary)
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading).contentShape(
                  Rectangle())
              }.buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false))
              Line()
            }
            if (store.snapshot?.projects ?? []).isEmpty {
              EmptyWorkspace(
                title: tr("Проектов пока нет", "No projects yet"), symbol: "folder",
                detail: tr("Создай проект в боковом меню.", "Create a project in the sidebar.")
              ).frame(minHeight: 120)
            }
          }.padding(.trailing, 4)
        }
      }.momentumScrollEdge().frame(height: 350)
      Line()
      HStack {
        Text(
          tr("Неясные записи сохраняются во «Входящие».", "Unclear captures are saved in Inbox.")
        ).font(.caption).foregroundStyle(.secondary)
        Spacer()
        Button(L("Закрыть"), action: close).buttonStyle(MomentumPrimaryStyle()).keyboardShortcut(
          .cancelAction)
      }
    }.padding(26).frame(width: 570).background(ink)
      .momentumSheet(item: $editing) { p in ProjectEditor(store: store, project: p) }
  }
}
struct ExperimentalSettings: View {
  @AppStorage(momentumExperimentsKey) private var enabled = false
  private func tr(_ ru: String, _ en: String) -> String { momentumIsEnglish() ? en : ru }
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text(tr("Экспериментальные функции", "Experimental features")).font(.title2.weight(.semibold))
      Text(
        tr(
          "Эти функции ещё дорабатываются. Можно включить их для тестирования или скрыть, чтобы оставить только стабильные разделы.",
          "These features are still in development. Turn them on to test, or keep only stable sections visible."
        )
      ).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 13) {
        Image(systemName: "flask").font(.system(size: 21, weight: .medium)).foregroundStyle(accent)
        VStack(alignment: .leading, spacing: 4) {
          Text(tr("Включить эксперименты", "Enable experiments")).font(.headline)
          Text(
            enabled
              ? tr("Разделы доступны в боковом меню.", "Sections are visible in the sidebar.")
              : tr(
                "Разделы скрыты. Данные остаются на месте.", "Sections hidden. Data stays intact.")
          ).font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Toggle("", isOn: $enabled).toggleStyle(.switch).labelsHidden().accessibilityLabel(
          tr("Включить эксперименты", "Enable experiments"))
      }.padding(16).background(surface, in: RoundedRectangle(cornerRadius: 10)).overlay(
        RoundedRectangle(cornerRadius: 10).strokeBorder(hairline))
      Line()
      feature(
        "point.3.connected.trianglepath.dotted", "Canvas",
        tr(
          "Связанные карточки, заметки и граф исследований.",
          "Linked cards, notes and research graph."))
      Line()
      feature(
        "square.grid.3x3", L("Карта прогресса"),
        tr(
          "Территория, которая растёт с выполненными задачами.",
          "Territory that grows with completed tasks."))
      Line()
      feature(
        "film.stack", tr("Исходники для эдитов", "Edit source tools"),
        tr("Импорт собственных роликов в разделе музыки.", "Import your own footage in Music."))
    }
  }
  private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
    HStack(spacing: 12) {
      Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary)
        .frame(width: 24)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.system(size: 14, weight: .medium))
        Text(detail).font(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      Text(enabled ? tr("Включено", "On") : tr("Скрыто", "Hidden")).font(.caption).foregroundStyle(
        enabled ? accent : .secondary)
    }
  }
}
struct SettingsScreen: View {
  @AppStorage(momentumLanguageKey) private var interfaceLanguage = "ru"
  @ObservedObject var store: Store
  @ObservedObject var calendarSync: CalendarSync
  @State var showToken = false
  @State var manageConnection = false
  @State var showCaptureGuide = false
  @State var showExperiments = false
  @AppStorage(momentumExperimentsKey) private var experimentsEnabled = false
  @State var disconnect = false
  @State var token = ""
  @State var busy = false
  @State var lang = "ru"
  @State var chosenModel = "small"
  @State var section = "telegram"
  @State var localError: String?
  var onSectionChange: (String) -> Void = { _ in }
  var releaseMonitor: ReleaseUpdateMonitor? = nil
  var tg: Telegram? { store.snapshot?.telegram }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        Heading(title: L("Настройки"))
        HStack(alignment: .center) {
          VStack(alignment: .leading, spacing: 4) {
            Text(L("Язык приложения")).font(.headline)
          }
          Spacer()
          MomentumTabs(
            selection: $interfaceLanguage, items: [("ru", "Русский"), ("en", "English")],
            compact: true
          ).frame(width: 166)
        }.padding(.vertical, 4)
        Line()

        MomentumTabs(
          selection: $section,
          items: [
            ("profile", helpCopy("Профиль", "Profile")), ("telegram", "Telegram"),
            ("voice", L("Диктовка")), ("calendar", L("Календарь")),
            ("appearance", L("Внешний вид")),
            ("automation", helpCopy("Автоматизация", "Automation")),
            ("data", helpCopy("Дополнительно", "Advanced")),
          ])
        Line()
        Group {
          if section == "profile" {
            WelcomeProfileSettings(store: store)
          } else if section == "telegram" {
            telegramSection
          } else if section == "voice" {
            voiceSection
          } else if section == "calendar" {
            CalendarIntegrationSettings(store: store, sync: calendarSync)
          } else if section == "appearance" {
            AppearanceSettings()
          } else if section == "automation" {
            automationSection
          } else {
            dataSection
          }
        }
        .id(section).transition(
          .asymmetric(
            insertion: .opacity.combined(with: .offset(x: 12)),
            removal: .opacity.combined(with: .offset(x: -8)))
        )
        .animation(.easeInOut(duration: 0.24), value: section)
      }.padding(28).frame(maxWidth: 850, alignment: .leading).frame(
        maxWidth: .infinity, alignment: .center)
    }.momentumScrollEdge()
      .onAppear {
        lang = tg?.voiceLanguage ?? "ru"
        chosenModel = tg?.voiceModel ?? "small"
        if section == "experimental" {
          section = "data"
          showExperiments = true
        }
      }
      .onChange(of: section) { _, value in onSectionChange(value) }
      .momentumSheet(isPresented: $showToken) {
        VStack(alignment: .leading, spacing: 15) {
          MomentumModalHeader(
            title: L("Подключить Telegram"),
            subtitle: helpCopy(
              "Вставь токен отдельного бота из BotFather. Momentum автоматически установит имя, аватар и описание бота.",
              "Enter a token from a dedicated BotFather bot. Momentum automatically sets its name, avatar and description."
            ),
            close: {
              showToken = false
              token = ""
              localError = nil
            }, disabled: busy)
          SecureField("Bot token", text: $token).textFieldStyle(.roundedBorder)
          if let localError { Text(localError).font(.caption).foregroundStyle(.red) }
          HStack {
            Spacer()
            Button(L("Отмена")) {
              showToken = false
              token = ""
            }.buttonStyle(MomentumGlassStyle()).disabled(busy)
            Button(L("Проверить и подключить")) {
              busy = true
              localError = nil
              Task {
                defer { busy = false }
                do {
                  _ = try await store.request(
                    "telegram/connect", method: "POST", data: ["token": token])
                  token = ""
                  showToken = false
                  await store.refresh()
                } catch { localError = error.localizedDescription }
              }
            }.buttonStyle(MomentumPrimaryStyle()).disabled(token.isEmpty || busy)
          }
        }.padding(28).frame(width: 480)
      }
      .momentumSheet(isPresented: $showCaptureGuide) {
        RoutingSettingsPanel(store: store, close: { showCaptureGuide = false })
      }
      .momentumSheet(isPresented: $showExperiments) {
        VStack(alignment: .leading, spacing: 19) {
          MomentumModalHeader(
            title: helpCopy("Эксперименты", "Experiments"), close: { showExperiments = false })
          ExperimentalSettings()
        }.padding(26).frame(width: 590)
      }
      .momentumConfirmation(
        L("Отключить Telegram от Momentum?"), isPresented: $disconnect, confirm: L("Отключить")
      ) { Task { _ = await store.mutate("telegram/disconnect") } }
  }
  var telegramSection: some View {
    VStack(alignment: .leading, spacing: 19) {
      HStack(spacing: 15) {
        TelegramBrandIcon(size: 48)
        VStack(alignment: .leading, spacing: 5) {
          Text("Telegram").font(.system(size: 20, weight: .semibold))
          Text(
            tg?.username.isEmpty == false
              ? "@" + (tg?.username ?? "") : L("Личные записи с телефона")
          ).font(.subheadline).foregroundStyle(.secondary)
          HStack(spacing: 6) {
            Circle().fill(tg?.available == true && tg?.owner == true ? accent : muted).frame(
              width: 6, height: 6)
            Text(
              tg?.owner == true && tg?.available == true
                ? helpCopy("Подключён", "Connected") : tg?.statusLabel ?? L("Не подключён")
            ).font(.caption).foregroundStyle(.secondary)
          }
        }
        Spacer()
        if let t = tg, t.configured,
          let url = URL(
            string: "https://t.me/" + t.username + (t.owner ? "" : "?start=" + t.pairCode)),
          !t.username.isEmpty
        {
          Link(destination: url) {
            Label(
              t.owner ? helpCopy("Открыть бота", "Open bot") : L("Привязать Telegram"),
              systemImage: "arrow.up.right")
          }.buttonStyle(MomentumPrimaryStyle())
        } else if tg?.configured != true {
          Button(L("Подключить")) { showToken = true }.buttonStyle(MomentumPrimaryStyle())
        }
      }.padding(.vertical, 8)
      Line()
      if let t = tg, t.configured {
        SettingsDisclosure(title: L("Управление подключением"), expanded: $manageConnection) {
          HStack(spacing: 10) {
            Button(L("Заменить токен")) {
              showToken = true
              localError = nil
            }.buttonStyle(MomentumGlassStyle())
            Button(L("Отключить"), role: .destructive) { disconnect = true }.buttonStyle(
              MomentumDangerStyle())
            Spacer()
          }
        }
        Line()
        VStack(alignment: .leading, spacing: 11) {
          Text(L("Команды")).font(.headline)
          ForEach(
            [
              ("/today", L("План")), ("/projects", L("Проекты")), ("/inbox", L("Входящие")),
              ("/recap", L("Итоги и эдит")), ("/help", helpCopy("Триггеры", "Triggers")),
            ], id: \.0
          ) { item in
            HStack {
              Text(item.0).font(.system(.body, design: .monospaced)).foregroundStyle(accent).frame(
                width: 100, alignment: .leading)
              Text(item.1).foregroundStyle(.secondary)
            }
          }
        }
      } else {
        Text(L("Подключи собственного бота из BotFather, чтобы работать с Momentum на телефоне."))
          .foregroundStyle(.secondary)
      }
    }
  }
  var voiceSection: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack {
        VStack(alignment: .leading, spacing: 5) {
          Text(L("Локальная диктовка")).font(.title2.weight(.semibold))
          Text(L("Аудио остаётся на твоём сервере.")).foregroundStyle(.secondary)
        }
        Spacer()
        Label(
          tg?.voice == true ? L("Готово") : L("Не настроено"),
          systemImage: tg?.voice == true ? "checkmark.circle.fill" : "exclamationmark.circle"
        ).foregroundStyle(tg?.voice == true ? accent : .orange)
      }
      if tg?.voice != true {
        Text(L("Для голосового ввода установи дополнительные зависимости и локальную модель. Инструкция — в README."))
          .font(.caption).foregroundStyle(.secondary)
      }
      Line()
      MomentumDropdown(
        title: L("Язык"), selection: $lang,
        items: [("ru", L("Русский")), ("en", L("Английский")), ("auto", L("Авто"))],
        showsLabel: true
      ).onChange(of: lang) { _, v in
        if v != tg?.voiceLanguage {
          Task { _ = await store.mutate("preferences", "POST", ["voice_language": v]) }
        }
      }
      Line()
      MomentumDropdown(
        title: L("Точность"), selection: $chosenModel,
        items: (tg?.voiceModels ?? ["small"]).map {
          (
            $0,
            $0 == "turbo"
              ? L("Turbo · высокая точность")
              : $0 == "small" ? L("Small · баланс") : L("Base · быстро")
          )
        }, showsLabel: true
      ).onChange(of: chosenModel) { _, v in
        if v != tg?.voiceModel {
          Task { _ = await store.mutate("preferences", "POST", ["voice_model": v]) }
        }
      }
      Text(
        L(
          "Turbo требует больше памяти во время обработки, но не работает между сообщениями. Ошибочную запись можно открыть и распознать заново."
        )
      ).font(.caption).foregroundStyle(.secondary)
    }
  }
  private func settingLink(
    _ title: String, _ detail: String, icon: String, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 14) {
        Image(systemName: icon).font(.system(size: 19, weight: .medium)).foregroundStyle(accent)
          .frame(width: 28)
        VStack(alignment: .leading, spacing: 5) {
          Text(title).font(.system(size: 15, weight: .semibold))
          Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
        }
        Spacer()
        Text(helpCopy("Открыть", "Open")).font(.system(size: 12, weight: .medium)).foregroundStyle(
          .secondary)
        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
          .foregroundStyle(.secondary)
      }.padding(15).frame(maxWidth: .infinity, alignment: .leading).background(
        surface, in: RoundedRectangle(cornerRadius: 10)
      ).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hairline)).contentShape(Rectangle())
    }.buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: true, pressed: false))
  }
  var automationSection: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text(helpCopy("Автоматизация", "Automation")).font(.title2.weight(.semibold))
      Text(
        helpCopy(
          "Momentum распределяет голосовые и текстовые записи по ключевым словам. Не нужно вручную выбирать раздел каждый раз.",
          "Momentum routes voice and text captures by keywords. No need to pick a section every time."
        )
      ).font(.subheadline).foregroundStyle(.secondary)
      settingLink(
        helpCopy("Триггеры и автосортировка", "Triggers & automatic routing"),
        helpCopy(
          "Правила, примеры фраз и псевдонимы проектов.",
          "Rules, example phrases and project aliases."), icon: "arrow.triangle.branch"
      ) { showCaptureGuide = true }
      Line()
      HStack(spacing: 12) {
        Image(systemName: "tray").foregroundStyle(.secondary)
        Text(
          helpCopy(
            "Неясные записи попадают во «Входящие» — ничего не теряется.",
            "Unclear captures go to Inbox — nothing is lost.")
        ).font(.caption).foregroundStyle(.secondary)
      }
    }
  }
  var dataSection: some View {
    VStack(alignment: .leading, spacing: 18) {
      settingLink(
        helpCopy("Экспериментальные функции", "Experimental features"),
        experimentsEnabled
          ? helpCopy("Canvas и карта прогресса включены.", "Canvas and Progress Map enabled.")
          : helpCopy(
            "Canvas, карта прогресса и инструменты исходников скрыты.",
            "Canvas, Progress Map and source tools are hidden."), icon: "flask"
      ) { showExperiments = true }
      Line()
      LabeledContent(L("Хранение"), value: L("Локальная SQLite"))
      Line()
      HStack {
        VStack(alignment: .leading, spacing: 4) {
          Text(L("Экспорт")).font(.headline)
          Text(L("Задачи, проекты, заметки и фокус в JSON.")).font(.caption).foregroundStyle(
            .secondary)
        }
        Spacer()
        Button(L("Экспортировать…")) { store.export() }.buttonStyle(MomentumGlassStyle())
      }
      Line()
      if let releaseMonitor { ReleaseStatusPanel(monitor: releaseMonitor) }
      else {
        LabeledContent(L("Версия"), value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Momentum")
      }
    }
  }
}
#if !RECAP_PREVIEW
  @main struct MomentumApp: App {
    @AppStorage(momentumLanguageKey) private var interfaceLanguage = "ru"
    var body: some Scene {
      WindowGroup { RootView() }.defaultSize(width: 1360, height: 850)
        .windowStyle(.automatic)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .commands {
          CommandGroup(replacing: .newItem) {}
          CommandGroup(after: .windowArrangement) {
            Button(L("Полноэкранный режим")) {
              NSApp.keyWindow?.toggleFullScreen(nil)
            }.keyboardShortcut("f", modifiers: [.command, .control])
          }
        }
    }
  }

#endif

// MARK: - Project information and local help
private func helpCopy(_ ru: String, _ en: String) -> String { momentumIsEnglish() ? en : ru }
struct HelpQuestion: Identifiable {
  let id: String
  let group: String
  let questionRU: String
  let questionEN: String
  let answerRU: String
  let answerEN: String
  var destination: String? = nil
  var question: String { helpCopy(questionRU, questionEN) }
  var answer: String { helpCopy(answerRU, answerEN) }
  func matches(_ input: String) -> Bool {
    let q = input.trimmingCharacters(in: .whitespacesAndNewlines)
    return q.isEmpty
      || [questionRU, questionEN, answerRU, answerEN].contains {
        $0.localizedCaseInsensitiveContains(q)
      }
  }
}
enum ProjectHelpContent {
  static let groups: [(String, String, String)] = [
    ("all", "Все", "All"), ("start", "Начало работы", "Getting started"),
    ("telegram", "Telegram", "Telegram"), ("organize", "Планирование", "Planning"),
    ("rewards", "Мотивация", "Motivation"), ("privacy", "Данные и приватность", "Data & privacy"),
  ]
  static let questions: [HelpQuestion] = [
    .init(
      id: "capture", group: "start", questionRU: "Как начать работать с Momentum?",
      questionEN: "How do I get started?",
      answerRU:
        "Добавь первую задачу на странице «Сегодня» или нажми ⌘N для быстрой записи. Создай проект для долгосрочной цели. ⌘K открывает поиск по записям и проектам.",
      answerEN:
        "Add your first task on Today, or press ⌘N for quick capture. Create a project for a longer-term goal. ⌘K searches your records and projects.",
      destination: "today"),
    .init(
      id: "routing", group: "start", questionRU: "Как автоматически распределяются записи?",
      questionEN: "How are records sorted automatically?",
      answerRU:
        "Используй простые слова «идея», «заметка», «сегодня», «завтра» или название своего проекта. Отдельные мысли можно разделять новой строкой. Неясная запись попадёт во входящие, где её можно отредактировать.",
      answerEN:
        "Use simple phrases such as “idea”, “note”, “today”, “tomorrow”, or your project name. Separate thoughts with a new line. Ambiguous records go to the inbox, where you can edit them.",
      destination: "inbox"),
    .init(
      id: "bot", group: "telegram", questionRU: "Как подключить Telegram?",
      questionEN: "How do I connect Telegram?",
      answerRU:
        "Создай отдельного бота через @BotFather. В настройках Momentum выбери Telegram → Подключить, вставь токен в защищённое поле и открой ссылку привязки. Нажми Start в личном чате бота. Не публикуй токен.",
      answerEN:
        "Create a separate bot with @BotFather. In Momentum Settings, choose Telegram → Connect, enter the token in the protected field and follow the pairing link. Press Start in your bot's private chat. Never publish your token.",
      destination: "settings"),
    .init(
      id: "botcommands", group: "telegram", questionRU: "Какие команды доступны в Telegram?",
      questionEN: "Which Telegram commands are available?",
      answerRU:
        "/start открывает меню, /today — план, /projects — проекты, /inbox — входящие, /recap — итоги. Отправляй текст, фото с подписью и голосовые; исходные вложения сохраняются вместе с записями.",
      answerEN:
        "/start opens the menu, /today opens your plan, /projects lists projects, /inbox opens your inbox, and /recap opens the recap. Send text, captioned photos and voice messages; originals are saved with the records."
    ),
    .init(
      id: "botavailability", group: "telegram",
      questionRU: "Почему бот не отвечает, когда Mac выключен?",
      questionEN: "Why does the bot stop when my Mac is off?",
      answerRU:
        "Боту нужен работающий сервер Momentum и интернет. Если сервер запущен на Mac и Mac выключен или спит, сообщения могут ждать обработки. Для постоянной работы сервер можно размещать на отдельной машине, не открывая локальный порт в интернет.",
      answerEN:
        "The bot needs a running Momentum server and an internet connection. If your server is on a sleeping or powered-off Mac, messages may wait. A separate always-on machine can host the server without exposing the local port to the internet.",
      destination: "settings"),
    .init(
      id: "voice", group: "telegram", questionRU: "Как работает голосовой ввод?",
      questionEN: "How does voice capture work?",
      answerRU:
        "Распознавание голоса можно настроить в разделе «Диктовка». Оно выполняется локально по запросу, не требует постоянно работающей языковой модели. Если запись распознана неверно, открой её и исправь текст.",
      answerEN:
        "Configure speech recognition in Settings → Dictation. It runs locally on demand, without an always-running language model. If the transcription is inaccurate, open the record and correct it.",
      destination: "settings"),
    .init(
      id: "notes", group: "organize", questionRU: "Как хранить заметки, ссылки и фотографии?",
      questionEN: "How do I keep notes, links and photos?",
      answerRU:
        "В «Заметках» можно работать с текстом, списками, вложениями и ссылками на записи. Изменения текста сохраняются автоматически. Экспериментальный Canvas можно включить в настройках; исходные записи остаются отдельными.",
      answerEN:
        "Notes support text, lists, attachments and record links. Text changes are saved automatically. Enable experimental Canvas in Settings to assemble connected cards and arrows; original records stay separate.",
      destination: "notes"),
    .init(
      id: "repeat", group: "organize", questionRU: "Как создать ежедневную привычку?",
      questionEN: "How do I create a daily habit?",
      answerRU:
        "Открой обычный редактор задачи и включи ежедневное повторение. Задай период и целевую норму. Каждый день появится отдельная задача; пропуски отмечаются при следующем обновлении.",
      answerEN:
        "Open the regular task editor and enable daily recurrence. Set the period and target. A separate task appears for each day; missed days are recorded at the next refresh.",
      destination: "tasks"),
    .init(
      id: "apple", group: "organize", questionRU: "Можно ли синхронизировать календарь с iPhone?",
      questionEN: "Can I sync the calendar with my iPhone?",
      answerRU:
        "В настройках календаря подключи Apple Календарь и Напоминания, предоставь разрешение и выбери нужный календарь или список iCloud. Синхронизация зависит от разрешений macOS и доступности iCloud.",
      answerEN:
        "Connect Apple Calendar and Reminders in calendar settings, grant permission and select the iCloud calendar or list. Synchronization depends on macOS permissions and iCloud availability.",
      destination: "calendar"),
    .init(
      id: "unlock", group: "rewards", questionRU: "Почему итоги дня заблокированы?",
      questionEN: "Why is my daily recap locked?",
      answerRU:
        "Это награда за действие. Выполни хотя бы одну настоящую задачу за этот день, затем нажми «Разблокировать» в итогах. Статистика использует реальные выполненные задачи, а не время просмотра приложения.",
      answerEN:
        "It is a reward for taking action. Complete at least one real task on that day, then choose Unlock in Daily Recap. The statistics reflect actual completed tasks, not time spent viewing the app.",
      destination: "recap"),
    .init(
      id: "edits", group: "rewards", questionRU: "Как создать эдит или выбрать музыку?",
      questionEN: "How do I create an edit or choose music?",
      answerRU:
        "В разделе «Музыка» можно добавить свои локальные треки. В итогах выбери трек, случайный вариант или своё видео. Генератору нужны подходящие движущиеся исходники и музыка; используй файлы, на которые у тебя есть права.",
      answerEN:
        "Add local tracks in Music. In the daily recap, select a track, a random edit or your own video. The generator needs suitable moving footage and audio; use files you have rights to use.",
      destination: "momentum"),
    .init(
      id: "map", group: "rewards", questionRU: "Как работает карта прогресса?",
      questionEN: "How does the progress map work?",
      answerRU:
        "Включи экспериментальные функции в настройках, чтобы увидеть карту. Выполнение любой задачи автоматически добавляет клетку прогресса. Отдельно расставлять клетки не нужно. Карта визуализирует сделанное, а не количество открытий приложения.",
      answerEN:
        "Enable experimental features in Settings to see the map. Completing any task automatically adds a progress cell. You do not have to place cells yourself. The map reflects work completed, not app launches.",
      destination: "progress"),
    .init(
      id: "storage", group: "privacy", questionRU: "Где хранятся мои данные?",
      questionEN: "Where is my data stored?",
      answerRU:
        "Задачи, заметки и проекты находятся в SQLite на твоём сервере Momentum. Вложения хранятся в его папке data. На текущем Mac данные находятся в ~/Library/Application Support/Momentum/data. Telegram и Apple-синхронизация работают отдельно.",
      answerEN:
        "Tasks, notes and projects live in SQLite on your Momentum server. Attachments are stored in its data directory. On this Mac the data lives in ~/Library/Application Support/Momentum/data. Telegram and Apple sync operate separately.",
      destination: "settings"),
    .init(
      id: "backup", group: "privacy", questionRU: "Как сохранить резервную копию?",
      questionEN: "How do I back up my data?",
      answerRU:
        "Настройки → Данные → Экспортировать сохраняет задачи, заметки, проекты и фокус в JSON. Для полной резервной копии останови сервер безопасно и скопируй папку data целиком, включая вложения и медиатеку.",
      answerEN:
        "Settings → Data → Export saves tasks, notes, projects and focus records as JSON. For a full backup, safely stop the server and copy its entire data directory, including attachments and media.",
      destination: "settings"),
    .init(
      id: "privacy", group: "privacy", questionRU: "Отправляет ли Momentum записи в ИИ или облако?",
      questionEN: "Does Momentum send my notes to AI or the cloud?",
      answerRU:
        "Для основной работы не нужен облачный ИИ: база и правила обработки локальные. При использовании Telegram сообщения проходят через Telegram; при подключении Apple данные выбранных событий и напоминаний могут синхронизироваться iCloud. Не отправляй секреты боту и не открывай сервер напрямую в интернет.",
      answerEN:
        "Core features do not require cloud AI: the database and routing rules are local. When you use Telegram, messages pass through Telegram; connected Apple events and reminders may sync through iCloud. Do not send secrets to the bot or expose the server directly to the internet."
    ),
  ]
  static func projectX(_ raw: String?) -> URL? {
    guard let raw, let u = URL(string: raw), let host = u.host?.lowercased(),
      ["x.com", "www.x.com", "twitter.com", "www.twitter.com"].contains(host), u.scheme == "https",
      u.path.count > 1, u.user == nil, u.password == nil, u.query == nil
    else { return nil }
    return u
  }
}
struct ProjectHelpScreen: View {
  @State private var section: String
  @State private var category = "all"
  @State private var query: String
  @State private var openQuestions: Set<String>
  var navigate: (String) -> Void
  var version: String
  var releaseMonitor: ReleaseUpdateMonitor?
  var openSupport: (() -> Void)?
  init(
    initialSection: String = "about", initialQuery: String = "", initialExpanded: Set<String> = [],
    version: String? = nil, releaseMonitor: ReleaseUpdateMonitor? = nil, openSupport: (() -> Void)? = nil, navigate: @escaping (String) -> Void
  ) {
    _section = State(initialValue: initialSection)
    _query = State(initialValue: initialQuery)
    _openQuestions = State(initialValue: initialExpanded)
    self.navigate = navigate
    self.releaseMonitor = releaseMonitor
    self.openSupport = openSupport
    self.version =
      version
      ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
  }
  var filtered: [HelpQuestion] {
    ProjectHelpContent.questions.filter {
      (category == "all" || $0.group == category) && $0.matches(query)
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 17) {
        Heading(title: helpCopy("О проекте", "About Momentum"))
        MomentumTabs(
          selection: $section,
          items: [
            ("about", helpCopy("Обзор", "Overview")),
            ("faq", helpCopy("FAQ и помощь", "FAQ & help")),
            ("contacts", helpCopy("Контакты", "Contacts")),
          ])
        Line()
      }.padding(.horizontal, 28).padding(.top, 27).frame(maxWidth: 920, alignment: .leading).frame(
        maxWidth: .infinity)
      ScrollView {
        VStack(alignment: .leading, spacing: 23) {
          if section == "about" { about } else if section == "contacts" { contacts } else { faq }
        }.padding(.horizontal, 28).padding(.vertical, 24).frame(maxWidth: 920, alignment: .leading)
          .frame(maxWidth: .infinity)
      }.momentumScrollEdge().id(section).transition(.opacity)
        .animation(.easeInOut(duration: 0.18), value: section)
    }
  }
  private var about: some View {
    VStack(alignment: .leading, spacing: 26) {
      VStack(alignment: .leading, spacing: 15) {
        HStack(spacing: 10) {
          Text("Momentum").font(.system(size: 43, weight: .semibold)).tracking(-2.2)
          Text(helpCopy("БЕТА", "BETA")).font(.system(size: 10, weight: .semibold)).tracking(1)
            .foregroundStyle(accent).padding(.horizontal, 8).padding(.vertical, 5).background(
              accent.opacity(0.10), in: Capsule())
          Spacer(minLength: 0)
        }
        Text(helpCopy("Меньше шума. Больше движения.", "Less noise. More momentum.")).font(
          .system(size: 22, weight: .medium)
        ).tracking(-0.4)
        Text(
          helpCopy(
            "Личное рабочее пространство для задач, идей, заметок и дисциплины. Планируй день, фиксируй мысли с телефона, а вечером смотри, что действительно изменилось.",
            "A personal workspace for tasks, ideas, notes and discipline. Plan your day, capture thoughts from your phone, and see what actually changed by the evening."
          )
        ).font(.system(size: 14)).foregroundStyle(muted).lineSpacing(5).fixedSize(
          horizontal: false, vertical: true)
        HStack(spacing: 12) {
          Text("macOS").font(.system(size: 12, weight: .medium))
          Circle().fill(accent).frame(width: 4, height: 4)
          Text(helpCopy("Версия", "Version") + " " + version).monospacedDigit()
          Spacer(minLength: 8)
          if let url = ProjectHelpContent.projectX(
            Bundle.main.object(forInfoDictionaryKey: "MomentumProjectXURL") as? String)
          {
            Link(destination: url) {
              Label(helpCopy("Проект в X", "Project on X"), systemImage: "arrow.up.right")
            }.foregroundStyle(accent)
          } else {
            HStack(spacing: 6) {
              Text("𝕏").font(.system(size: 15, weight: .medium))
              Text(helpCopy("Скоро", "Coming soon"))
            }.help(
              helpCopy(
                "Официальная ссылка появится после запуска.",
                "The official link will be added after launch."))
          }
        }.font(.system(size: 12)).foregroundStyle(.secondary)
      }
      Line()
      if let releaseMonitor { ReleaseStatusPanel(monitor: releaseMonitor); Line() }
      ProjectSupportAction(openSupport: openSupport)
      Line()
      VStack(alignment: .leading, spacing: 15) {
        Text(helpCopy("Начни с одного действия", "Start with one move")).font(
          .system(size: 19, weight: .semibold))
        routeRow(
          "checkmark.circle", helpCopy("Спланировать день", "Plan your day"),
          helpCopy(
            "Добавь задачу, назначь срок и начни фокус.",
            "Add a task, set a date and start a focus session."), "today")
        Line()
        routeRow(
          "paperplane", helpCopy("Подключить Telegram", "Connect Telegram"),
          helpCopy(
            "Сохраняй идеи, заметки и голосовые с телефона.",
            "Capture ideas, notes and voice messages from your phone."), "settings")
        Line()
        routeRow(
          "chart.line.uptrend.xyaxis",
          helpCopy("Заработать дневную награду", "Earn your daily reward"),
          helpCopy(
            "Выполни задачу и открой итоги дня.", "Complete a task and unlock your daily recap."),
          "recap")
      }
      Line()
      VStack(alignment: .leading, spacing: 14) {
        Text(helpCopy("Информация", "Information")).font(.system(size: 19, weight: .semibold))
        HStack(alignment: .top, spacing: 12) {
          Image(systemName: "externaldrive").foregroundStyle(accent).frame(width: 22)
          VStack(alignment: .leading, spacing: 5) {
            Text(helpCopy("Локальное хранение", "Local storage")).font(
              .system(size: 14, weight: .medium))
            Text(
              helpCopy(
                "Твои записи остаются на сервере Momentum. Подключения Telegram и Apple настраиваются отдельно.",
                "Your records stay on your Momentum server. Telegram and Apple connections are configured separately."
              )
            ).foregroundStyle(muted).font(.system(size: 12.5)).fixedSize(
              horizontal: false, vertical: true)
          }
          Spacer(minLength: 0)
        }

      }
    }
  }
  private var contacts: some View {
    VStack(alignment: .leading, spacing: 22) {
      VStack(alignment: .leading, spacing: 9) {
        Text(helpCopy("Связь с Momentum", "Get in touch")).font(
          .system(size: 26, weight: .semibold)
        ).tracking(-0.5)
        Text(
          helpCopy(
            "Автор проекта и официальные каналы. Идеи, отзывы и сообщения об ошибках.",
            "The creator and official channels. Ideas, feedback and bug reports.")
        ).font(.system(size: 14)).foregroundStyle(muted).fixedSize(
          horizontal: false, vertical: true)
      }
      Line()
      VStack(alignment: .leading, spacing: 14) {
        Text(helpCopy("РАЗРАБОТЧИК", "DEVELOPER")).font(.system(size: 11, weight: .semibold))
          .tracking(1.2).foregroundStyle(muted)
        HStack(spacing: 15) {
          Image(systemName: "person.crop.circle").font(.system(size: 32, weight: .light))
            .foregroundStyle(accent).frame(width: 44, height: 44)
          VStack(alignment: .leading, spacing: 5) {
            Text(
              contactValue("MomentumDeveloperName")
                ?? helpCopy("Автор Momentum", "Momentum creator")
            ).font(.system(size: 18, weight: .semibold))
            Text(
              contactValue("MomentumDeveloperHandle")
                ?? helpCopy("Ник пока не указан", "Handle not set yet")
            ).font(.system(size: 13)).foregroundStyle(muted)
          }
          Spacer(minLength: 0)
        }
        contactLink(helpCopy("X разработчика", "Developer on X"), "MomentumDeveloperXURL")
      }
      Line()
      VStack(alignment: .leading, spacing: 14) {
        Text(helpCopy("ПРОЕКТ", "PROJECT")).font(.system(size: 11, weight: .semibold)).tracking(1.2)
          .foregroundStyle(muted)
        contactLink(helpCopy("Momentum в X", "Momentum on X"), "MomentumProjectXURL")
      }
      Line()
      VStack(alignment: .leading, spacing: 12) {
        Text(helpCopy("Нужна помощь?", "Need help?")).font(.system(size: 17, weight: .semibold))
        Button {
          section = "faq"
        } label: {
          HStack(spacing: 12) {
            Image(systemName: "questionmark.circle").foregroundStyle(accent)
            Text(helpCopy("Открыть FAQ", "Open FAQ"))
            Spacer()
            Image(systemName: "arrow.up.right").font(.system(size: 11)).foregroundStyle(muted)
          }.contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
    }
  }
  private func contactValue(_ key: String) -> String? {
    let defaults = [
      "MomentumDeveloperName": "$ki $ki", "MomentumDeveloperHandle": "@swighno",
      "MomentumDeveloperXURL": "https://x.com/swighno",
    ]
    guard let raw = (Bundle.main.object(forInfoDictionaryKey: key) as? String) ?? defaults[key]
    else { return nil }
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return value.isEmpty ? nil : value
  }
  @ViewBuilder private func contactLink(_ title: String, _ key: String) -> some View {
    let url = ProjectHelpContent.projectX(contactValue(key))
    let row = HStack(spacing: 13) {
      Text("𝕏").font(.system(size: 22, weight: .medium)).frame(width: 30)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.system(size: 14, weight: .medium))
        Text(
          url.map { "@" + $0.lastPathComponent }
            ?? helpCopy("Ссылка пока не добавлена", "Link not added yet")
        ).font(.system(size: 12.5)).foregroundStyle(muted)
      }
      Spacer(minLength: 8)
      if url != nil {
        Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .medium))
          .foregroundStyle(accent)
      }
    }.padding(.horizontal, 9).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
    if let url {
      Link(destination: url) { row }.buttonStyle(.plain).modifier(
        MomentumHoverFeedback(enabled: true, pressed: false)
      ).accessibilityLabel(title)
    } else {
      row
    }
  }
  private func routeRow(_ icon: String, _ title: String, _ detail: String, _ id: String)
    -> some View
  {
    Button {
      navigate(id)
    } label: {
      HStack(alignment: .center, spacing: 13) {
        Image(systemName: icon).font(.system(size: 17, weight: .medium)).foregroundStyle(accent)
          .frame(width: 30)
        VStack(alignment: .leading, spacing: 5) {
          Text(title).font(.system(size: 14, weight: .medium))
          Text(detail).font(.system(size: 12.5)).foregroundStyle(muted).fixedSize(
            horizontal: false, vertical: true)
        }
        Spacer(minLength: 8)
        Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .medium))
          .foregroundStyle(.secondary)
      }.padding(.vertical, 6).contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
  private var faq: some View {
    VStack(alignment: .leading, spacing: 17) {
      HStack(spacing: 10) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(
          helpCopy("Поиск по вопросам и ответам", "Search questions and answers"), text: $query
        ).textFieldStyle(.plain).font(.system(size: 14))
        if !query.isEmpty {
          Button {
            query = ""
          } label: {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
          }.buttonStyle(.plain).accessibilityLabel(helpCopy("Очистить поиск", "Clear search"))
        }
      }.padding(12).background(surface.opacity(0.8), in: RoundedRectangle(cornerRadius: 8)).overlay(
        RoundedRectangle(cornerRadius: 8).strokeBorder(hairline))
      MomentumTabs(
        selection: $category, items: ProjectHelpContent.groups.map { ($0.0, helpCopy($0.1, $0.2)) },
        compact: true)
      if filtered.isEmpty {
        VStack(spacing: 12) {
          Image(systemName: "magnifyingglass").font(.system(size: 26)).foregroundStyle(.secondary)
          Text(helpCopy("Ничего не найдено", "No matching questions")).font(.headline)
          Text(
            helpCopy(
              "Попробуй другое слово или выбери все категории.",
              "Try another phrase or choose all categories.")
          ).font(.caption).foregroundStyle(muted)
          Button(helpCopy("Сбросить фильтры", "Reset filters")) {
            query = ""
            category = "all"
          }.buttonStyle(MomentumGlassStyle())
        }.frame(maxWidth: .infinity, minHeight: 200).padding(.vertical, 12)
      } else {
        ForEach(
          ProjectHelpContent.groups.filter {
            $0.0 != "all" && (category == "all" || $0.0 == category)
          }, id: \.0
        ) { group in
          let questions = filtered.filter { $0.group == group.0 }
          if !questions.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
              Text(helpCopy(group.1, group.2)).font(.system(size: 11, weight: .semibold)).tracking(
                0.6
              ).foregroundStyle(muted).padding(.bottom, 9)
              ForEach(questions) { question in
                questionRow(question)
                Line()
              }
            }
          }
        }
      }
    }
  }
  private func questionRow(_ question: HelpQuestion) -> some View {
    let expanded = openQuestions.contains(question.id)
    return VStack(alignment: .leading, spacing: 0) {
      Button {
        withAnimation(.easeInOut(duration: 0.18)) {
          if expanded {
            openQuestions.remove(question.id)
          } else {
            openQuestions.insert(question.id)
          }
        }
      } label: {
        HStack(spacing: 14) {
          Text(question.question).font(.system(size: 14, weight: .medium)).fixedSize(
            horizontal: false, vertical: true
          ).multilineTextAlignment(.leading)
          Spacer(minLength: 10)
          Image(systemName: expanded ? "minus" : "plus").font(.system(size: 12, weight: .medium))
            .foregroundStyle(expanded ? accent : muted)
        }.padding(.vertical, 13).contentShape(Rectangle())
      }.buttonStyle(.plain).accessibilityValue(
        expanded ? helpCopy("Раскрыт", "Expanded") : helpCopy("Свёрнут", "Collapsed"))
      if expanded {
        VStack(alignment: .leading, spacing: 11) {
          Text(question.answer).font(.system(size: 13)).foregroundStyle(muted).lineSpacing(4)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
          if let id = question.destination {
            Button {
              navigate(id)
            } label: {
              Label(helpCopy("Перейти в раздел", "Open section"), systemImage: "arrow.right").font(
                .system(size: 12, weight: .medium)
              ).foregroundStyle(accent)
            }.buttonStyle(.plain)
          }
        }.padding(.bottom, 15).transition(.opacity)
      }
    }
  }
}

// MARK: - Local profile and launch welcome
struct WelcomePlan {
  let remaining: Int
  let completed: Int
  init(remaining: Int, completed: Int) {
    self.remaining = max(0, remaining)
    self.completed = max(0, completed)
  }
  init(snapshot: Snapshot, localDay: String? = nil) {
    let day = localDay ?? snapshot.today
    remaining = Self.openTasks(in: snapshot.entries, day: day, includeOverdue: true).count
    completed =
      snapshot.entries.filter { $0.kind == "task" && String($0.completed?.prefix(10) ?? "") == day }
      .count
  }
  static func openTasks(in entries: [Entry], day: String, includeOverdue: Bool) -> [Entry] {
    entries.filter { e in
      guard e.kind == "task", !e.done, let due = e.due, !due.isEmpty else { return false }
      return includeOverdue ? due <= day : due == day
    }
  }
  var total: Int { remaining + completed }
  var detail: String {
    if remaining == 0 {
      return completed > 0
        ? helpCopy("План закрыт. Хорошая работа.", "Your plan is complete. Good work.")
        : helpCopy("Сегодня пока нет задач в плане.", "No tasks planned for today yet.")
    }
    if momentumIsEnglish() {
      return remaining == 1 ? "One task left today." : "\(remaining) tasks left today."
    }
    let n = remaining
    let word =
      (11...14).contains(n % 100)
      ? "задач" : n % 10 == 1 ? "задача" : (2...4).contains(n % 10) ? "задачи" : "задач"
    let verb = word == "задача" ? "осталась" : "осталось"
    return "На сегодня \(verb) \(n) \(word)."
  }
}
enum WelcomeGreeting {
  // Date is an absolute system instant. Read the opening Mac's current local timezone,
  // not the server's locale or a bundled example time.
  static func localHour(_ now: Date, zone: TimeZone = .autoupdatingCurrent) -> Int {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar.component(.hour, from: now)
  }
  static func localDay(_ now: Date, zone: TimeZone = .autoupdatingCurrent) -> String {
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = zone
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: now)
  }
  static func nickname(_ raw: String) -> String {
    String(
      raw.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(
        in: .whitespacesAndNewlines
      ).prefix(32))
  }
  static func title(hour: Int, nickname raw: String, english: Bool) -> String {
    let text: String
    switch hour {
    case 5..<12: text = english ? "Good morning" : "Доброе утро"
    case 12..<18: text = english ? "Good afternoon" : "Добрый день"
    case 18..<23: text = english ? "Good evening" : "Добрый вечер"
    default: text = english ? "Good night" : "Доброй ночи"
    }
    let name = nickname(raw)
    return name.isEmpty ? text + "." : text + ", " + name + "."
  }
}
// A short editorial title sequence. The Today workspace remains mounted beneath it.
enum WelcomeMotion {
  static let duration = 2.85
  static func reveal(_ elapsed: Double, from: Double, length: Double) -> Double {
    let x = max(0, min(1, (elapsed - from) / length))
    return x * x * (3 - 2 * x)
  }
}
struct WelcomeReveal: ViewModifier {
  let amount: Double
  func body(content: Content) -> some View {
    content.opacity(amount).offset(y: CGFloat(14 * (1 - amount))).blur(radius: 3 * (1 - amount))
  }
}
struct FullWindowWelcome: ViewModifier {
  let presented: Bool
  let nickname: String
  let date: Date
  let plan: WelcomePlan?
  let dismiss: () -> Void
  var fixedElapsed: Double? = nil
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func body(content: Content) -> some View {
    content.overlay {
      if presented {
        WelcomeScreen(
          nickname: nickname, date: date, plan: plan, onContinue: dismiss,
          fixedElapsed: fixedElapsed
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ink)
        .ignoresSafeArea(.all)
        .transition(reduceMotion ? .identity : .opacity)
        .zIndex(20)
        .task {
          if fixedElapsed == nil {
            do {
              try await Task.sleep(for: .milliseconds(Int(WelcomeMotion.duration * 1000)))
              dismiss()
            } catch {}
          }
        }
      }
    }
  }
}
struct WelcomeScreen: View {
  let nickname: String
  let date: Date
  let plan: WelcomePlan?
  var onContinue: () -> Void
  var fixedElapsed: Double? = nil
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var began = Date()
  @State private var settled = false
  var body: some View {
    ZStack {
      ink
      WorkspaceBackdrop().opacity(0.30)
      ink.opacity(0.53)
      if let elapsed = fixedElapsed {
        stage(elapsed)
      } else if reduceMotion || settled {
        stage(2)
      } else {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
          stage(context.date.timeIntervalSince(began))
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
      .accessibilityAddTraits(.isModal)
      .onAppear { began = Date() }
      .task {
        do {
          try await Task.sleep(for: .milliseconds(1450))
          settled = true
        } catch {}
      }
  }
  private func stage(_ elapsed: Double) -> some View {
    GeometryReader { geo in
      let amount = WelcomeMotion.reveal(elapsed, from: 0.03, length: 0.82)
      let greeting = WelcomeMotion.reveal(elapsed, from: 0.34, length: 0.76)
      let detail = WelcomeMotion.reveal(elapsed, from: 0.64, length: 0.72)
      VStack(spacing: 25) {
        Button(action: onContinue) {
          Text("momentum.")
            .font(.system(size: geo.size.width < 690 ? 28 : 35, weight: .semibold))
            .tracking(-1.2).foregroundStyle(uiTone.opacity(0.74))
            .lineLimit(1).minimumScaleFactor(0.60)
            .padding(.horizontal, 12).padding(.vertical, 4)
        }.buttonStyle(.plain)
          .modifier(WelcomeReveal(amount: amount))
          .keyboardShortcut(.cancelAction)
          .accessibilityLabel(helpCopy("Momentum. Перейти к плану", "Momentum. Go to Today"))
        VStack(spacing: 9) {
          Text(
            WelcomeGreeting.title(
              hour: WelcomeGreeting.localHour(date), nickname: nickname,
              english: momentumIsEnglish())
          )
          .font(.system(size: geo.size.width < 690 ? 32 : 47, weight: .medium))
          .tracking(-1.2).foregroundStyle(uiTone.opacity(0.97)).lineLimit(2).minimumScaleFactor(
            0.58
          )
          .multilineTextAlignment(.center).modifier(WelcomeReveal(amount: greeting))
          Text(plan?.detail ?? " ").font(.system(size: geo.size.width < 690 ? 14 : 17))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center).opacity(plan == nil ? 0 : 1).modifier(
              WelcomeReveal(amount: detail))
        }
      }.padding(.horizontal, 30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}
struct WelcomeProfileSettings: View {
  @ObservedObject var store: Store
  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      Text(helpCopy("Личный профиль", "Your profile")).font(.title2.weight(.semibold))
      MomentumXProfileCard()
    }
  }
}
