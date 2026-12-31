import AppKit
import SwiftUI

@main struct ProductPreview {
  @MainActor static func main() async throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let defaults = UserDefaults(suiteName: "Momentum.ProductPreview")!
    defer { defaults.removePersistentDomain(forName: "Momentum.ProductPreview") }
    defaults.set("en", forKey: momentumLanguageKey)
    UserDefaults.standard.set("en", forKey: momentumLanguageKey)
    defaults.set(false, forKey: momentumExperimentsKey)
    let date = "2026-12-31"
    let projects = [
      Project(
        id: "p1", name: "Momentum", color: "#8EAAA4", created: date, activeVersion: "v1",
        aliases: "momentum"),
      Project(
        id: "p2", name: "Studio", color: "#C7A987", created: date, activeVersion: nil,
        aliases: "studio"),
    ]
    let e = Entry(
      id: "test1", kind: "task", title: "Review the release", body: "", project: "p1", due: date,
      created: date, completed: date + "T13:00:00", source: "desktop", original: "",
      attachments: nil, versionId: "v1", noteFolder: nil, pinned: nil, updatedAt: nil)
    let clip = Clip(
      id: "qa-clip", name: "Demo", path: "nonexistent-fixture.mp4", theme: "recap", created: date,
      temporary: true, quote: "One day or day one.")
    let s = Snapshot(
      today: date, projects: projects, entries: [e], sessions: [], media: [clip],
      stats: Statistics(done: 1, planned: 1, plannedDone: 1, seconds: 3600, history: []),
      telegram: Telegram(
        configured: true, owner: true, voice: true, username: "momentum_demo_bot", pairCode: "",
        health: "online", lastPoll: date + "T16:00:00", voiceLanguage: "en", voiceModel: "small",
        voiceModels: ["small"]), csrf: "",
      versions: [
        ProjectVersion(
          id: "v1", projectId: "p1", label: "0.9.52", title: "Beta", description: "", created: date)
      ], dailyQuote: nil, progressGoal: 5,
      musicTracks: [
        MusicTrack(
          id: "a", name: "Local track", path: "fixture.m4a", link: nil, kind: "local",
          created: date, sourceKey: nil)
      ], footageCount: 0, noteFolders: [], noteItems: [], calendarEvents: nil)
    let n = Entry(
      id: "testnote", kind: "note", title: "Ideas for the next release",
      body: "Make the first run effortless.\n2^2 + 3/5\n**Ship the essentials first.**",
      project: nil, due: nil, created: date, completed: nil, source: "desktop", original: "",
      attachments: nil, versionId: nil, noteFolder: nil, pinned: nil, updatedAt: nil)
    let sn = Snapshot(
      today: date, projects: projects, entries: [n, e], sessions: [], media: [clip], stats: s.stats,
      telegram: s.telegram, csrf: "", versions: s.versions, dailyQuote: "One day or day one.",
      progressGoal: 5, musicTracks: s.musicTracks, footageCount: 0, noteFolders: [], noteItems: [],
      calendarEvents: nil)
    let store = Store()
    store.snapshot = sn
    let folder = CommandLine.arguments[1]
    var currentTheme = "dark"
    func render<V: View>(_ v: V, _ w: Double, _ h: Double, _ name: String) async throws {
      let rect = NSRect(x: 0, y: 0, width: w, height: h)
      let scheme: ColorScheme = currentTheme == "light" ? .light : .dark
      let appearance = NSAppearance(named: currentTheme == "light" ? .aqua : .darkAqua)!
      NSApplication.shared.appearance = appearance
      defaults.set(currentTheme, forKey: momentumThemeKey)
      let host = NSHostingView(
        rootView: v.frame(width: w, height: h).background(ink).environment(\.colorScheme, scheme)
          .defaultAppStorage(defaults))
      host.frame = rect
      let window = NSWindow(
        contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
      window.appearance = appearance
      window.contentView = host
      host.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      try await Task.sleep(for: .milliseconds(220))
      host.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
        fatalError("capture")
      }
      host.cacheDisplay(in: host.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: folder + "/" + currentTheme + "-" + name + ".png"))
    }
    let r = DailyReport(
      date: date, today: date, headline: "Plan complete.",
      message: "You showed up. Keep that pace.", quote: "One day or day one.", done: 1, planned: 1,
      plannedDone: 1, focusSeconds: 3600, sessionCount: 1, captured: 1, ideas: 0, notes: 1,
      remaining: 0, completed: [], projectTotals: [], history: [], timeline: [], clips: [],
      activeClipId: nil)
    let next = Entry(
      id: "test2", kind: "task", title: "Finish the product film", body: "Make the first cut.",
      project: "p1", due: date, created: date, completed: nil, source: "desktop", original: "",
      attachments: nil, versionId: "v1", noteFolder: nil, pinned: nil, updatedAt: nil)
    let active = Snapshot(
      today: date, projects: projects, entries: [next, e, n], sessions: [], media: [],
      stats: Statistics(done: 1, planned: 2, plannedDone: 1, seconds: 3600, history: []),
      telegram: s.telegram, csrf: "", versions: s.versions, dailyQuote: nil, progressGoal: 5,
      musicTracks: [], footageCount: 0, noteFolders: [], noteItems: [], calendarEvents: nil)
    store.snapshot = active
    func sidebar(_ section: String) -> some View {
      MomentumSidebar(
        selection: .constant(section), projects: projects, inboxCount: 0, recapUnread: false,
        focusText: "", search: {}, capture: {}, newProject: {}, openFocus: {},
        experimentsEnabled: false
      ).frame(width: 225)
    }
    try await render(
      HStack(spacing: 0) {
        sidebar("today")
        Divider()
        TodayScreen(
          store: store, s: active, new: { _ in }, play: { _ in nil }, beginFocus: { _ in },
          openRecap: {}, openProgress: {})
      }, 1300, 760, "Today")
    try await render(
      HStack(spacing: 0) {
        sidebar("notes")
        Divider()
        NotesWorkspace(store: store, s: active, openEntry: { _ in })
      }, 1240, 670, "Notes")
    try await render(
      HStack(spacing: 0) {
        sidebar("tasks")
        Divider()
        EntriesScreen(
          store: store, s: active, mode: "tasks", new: { _ in }, edit: { _ in },
          projectEdit: { _ in }, versionOpen: { _ in })
      }, 1200, 680, "Tasks")
    try await render(FocusScreen(store: store, clock: FocusClock()), 500, 600, "Focus")
    try await render(RecapCard(r: r), 960, 540, "Recap")
    currentTheme = "light"
    try await render(
      HStack(spacing: 0) {
        sidebar("today")
        Divider()
        TodayScreen(
          store: store, s: active, new: { _ in }, play: { _ in nil }, beginFocus: { _ in },
          openRecap: {}, openProgress: {})
      }, 1300, 760, "Today")
    print("Rendered native product screenshots using demonstration data.")
  }
}
