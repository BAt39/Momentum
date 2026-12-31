import AppKit
import EventKit
import SwiftUI

struct CalendarRecord: Codable, Identifiable {
  let id: String
  let title: String
  let body: String
  let eventDate: String?
  let startAt: String?
  let endAt: String?
  let allDay: Int
  let status: String
  let created: String
  let calendarRef: String?
  let recordKind: String?
  var isReminder: Bool { recordKind == "reminder" }
}
struct CalendarChoice: Identifiable {
  let id: String
  let title: String
  let source: String
}
enum CalendarManualSync { case events, reminders }
@MainActor final class CalendarSync: ObservableObject {
  let eventStore = EKEventStore()
  @Published var granted = false
  @Published var calendars: [CalendarChoice] = []
  @Published var selected: String = UserDefaults.standard.string(forKey: "momentumCalendarID") ?? ""
  @Published var automatic = UserDefaults.standard.bool(forKey: "momentumCalendarAuto")
  @Published var remindersGranted = false
  @Published var reminderLists: [CalendarChoice] = []
  @Published var reminderSelected: String =
    UserDefaults.standard.string(forKey: "momentumReminderID") ?? ""
  @Published var reminderAutomatic = UserDefaults.standard.bool(forKey: "momentumReminderAuto")
  @Published var error: String?
  @Published var busy = false
  init() { updateStatus() }
  func updateStatus() {
    granted = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    if granted {
      calendars = eventStore.calendars(for: .event).filter { $0.allowsContentModifications }.map {
        CalendarChoice(id: $0.calendarIdentifier, title: $0.title, source: $0.source.title)
      }.sorted { ($0.source, $0.title) < ($1.source, $1.title) }
    }
    remindersGranted = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    if remindersGranted {
      reminderLists = eventStore.calendars(for: .reminder).filter { $0.allowsContentModifications }
        .map { CalendarChoice(id: $0.calendarIdentifier, title: $0.title, source: $0.source.title) }
        .sorted { ($0.source, $0.title) < ($1.source, $1.title) }
    }
  }
  func request() async {
    do {
      granted = try await eventStore.requestFullAccessToEvents()
      updateStatus()
      if !granted { error = L("Доступ к календарю не предоставлен.") }
    } catch { self.error = error.localizedDescription }
  }
  func requestReminders() async {
    do {
      remindersGranted = try await eventStore.requestFullAccessToReminders()
      updateStatus()
      if !remindersGranted { error = L("Доступ к напоминаниям не предоставлен.") }
    } catch { self.error = error.localizedDescription }
  }
  func saveSettings() {
    UserDefaults.standard.set(selected, forKey: "momentumCalendarID")
    UserDefaults.standard.set(automatic, forKey: "momentumCalendarAuto")
    UserDefaults.standard.set(reminderSelected, forKey: "momentumReminderID")
    UserDefaults.standard.set(reminderAutomatic, forKey: "momentumReminderAuto")
  }
  func parse(_ s: String?) -> Date? {
    guard let s else { return nil }
    return ISO8601DateFormatter().date(from: s)
  }
  func syncPending(_ store: Store, manual: CalendarManualSync? = nil) async {
    guard !busy else { return }
    let records = (store.snapshot?.calendarEvents ?? []).filter { $0.status == "ready" }
    if records.isEmpty { return }
    busy = true
    defer { busy = false }
    let syncEvents = manual.map { $0 == .events } ?? automatic
    let syncReminders = manual.map { $0 == .reminders } ?? reminderAutomatic
    if syncEvents, granted, !selected.isEmpty,
      let calendar = eventStore.calendar(withIdentifier: selected),
      calendar.allowsContentModifications
    {
      for r in records where !r.isReminder {
        guard let start = parse(r.startAt), let end = parse(r.endAt), end > start else { continue }
        // A stable URL prevents duplicate calendar events if saving succeeded before API acknowledgement.
        let marker = URL(string: "momentum://calendar/" + r.id)!
        let predicate = eventStore.predicateForEvents(
          withStart: start.addingTimeInterval(-3600), end: end.addingTimeInterval(3600),
          calendars: [calendar])
        if let existing = eventStore.events(matching: predicate).first(where: { $0.url == marker })
        {
          _ = await store.mutate(
            "calendar/" + r.id + "/synced", "POST",
            ["calendar_ref": existing.eventIdentifier ?? r.id])
          continue
        }
        do {
          let e = EKEvent(eventStore: eventStore)
          e.calendar = calendar
          e.title = r.title
          e.startDate = start
          e.endDate = end
          e.isAllDay = r.allDay != 0
          e.notes = r.body
          e.url = marker
          try eventStore.save(e, span: .thisEvent, commit: true)
          _ = await store.mutate(
            "calendar/" + r.id + "/synced", "POST", ["calendar_ref": e.eventIdentifier ?? r.id])
        } catch {
          self.error = error.localizedDescription
          break
        }
      }
    }
    let pending = records.filter { $0.isReminder }
    guard !pending.isEmpty, syncReminders, remindersGranted, !reminderSelected.isEmpty,
      let list = eventStore.calendar(withIdentifier: reminderSelected),
      list.allowsContentModifications
    else { return }
    let predicate = eventStore.predicateForReminders(in: [list])
    let existing: [EKReminder]? = await withCheckedContinuation { continuation in
      eventStore.fetchReminders(matching: predicate) { result in
        continuation.resume(returning: result)
      }
    }
    // Never create a duplicate if retrieval failed. Retry on the next polling pass.
    guard let existing else {
      error = L("Не удалось проверить существующие напоминания.")
      return
    }
    for r in pending {
      let marker = URL(string: "momentum://reminders/" + r.id)!
      if let match = existing.first(where: { $0.url == marker }) {
        _ = await store.mutate(
          "calendar/" + r.id + "/synced", "POST", ["calendar_ref": match.calendarItemIdentifier])
        continue
      }
      do {
        let item = EKReminder(eventStore: eventStore)
        item.calendar = list
        item.title = r.title
        item.notes = r.body
        item.url = marker
        if r.allDay != 0, let day = r.eventDate {
          // Date-only reminders retain their calendar day, regardless of the device time zone.
          let parts = day.split(separator: "-").compactMap { Int($0) }
          guard parts.count == 3 else { continue }
          item.dueDateComponents = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        } else if let due = parse(r.startAt) {
          var calendar = Calendar(identifier: .gregorian)
          calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
          var components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: due)
          components.timeZone = calendar.timeZone
          item.dueDateComponents = components
          if due > Date() { item.addAlarm(EKAlarm(absoluteDate: due)) }
        } else if r.eventDate != nil {
          continue
        }
        try eventStore.save(item, commit: true)
        _ = await store.mutate(
          "calendar/" + r.id + "/synced", "POST", ["calendar_ref": item.calendarItemIdentifier])
      } catch {
        self.error = error.localizedDescription
        break
      }
    }
  }
}
// The local queue remains the source of truth. Calendar days match the
// server's Europe/Berlin key, including date-only records and DST boundaries.
struct MomentumDateField: View {
  let title: String
  @Binding var selection: Date
  var minimum: Date? = nil
  var maximum: Date? = nil
  var unset = false
  var onPick: (() -> Void)? = nil
  var onClear: (() -> Void)? = nil
  @State private var open = false
  @State private var month = Date()
  private var c: Calendar { MomentumMonth.calendar }
  private func tr(_ ru: String, _ en: String) -> String { momentumIsEnglish() ? en : ru }
  private func valid(_ d: Date) -> Bool {
    let k = MomentumMonth.key(d)
    return (minimum.map { k >= MomentumMonth.key($0) } ?? true)
      && (maximum.map { k <= MomentumMonth.key($0) } ?? true)
  }
  private func pick(_ d: Date) {
    guard valid(d) else { return }
    let time = c.dateComponents([.hour, .minute, .second], from: selection)
    selection =
      c.date(
        bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: d)
      ?? d
    onPick?()
    open = false
  }
  private func nav(_ delta: Int) -> some View {
    let next = MomentumMonth.addingMonth(delta, to: MomentumMonth.monthStart(month))
    let allowed =
      (minimum.map { MomentumMonth.monthStart(next) >= MomentumMonth.monthStart($0) } ?? true)
      && (maximum.map { MomentumMonth.monthStart(next) <= MomentumMonth.monthStart($0) } ?? true)
    return Button {
      month = next
    } label: {
      Image(systemName: delta < 0 ? "chevron.left" : "chevron.right").font(
        .system(size: 12, weight: .medium)
      ).frame(width: 34, height: 34).contentShape(Rectangle())
    }
    .buttonStyle(.plain).modifier(MomentumHoverFeedback(enabled: allowed, pressed: false)).disabled(
      !allowed
    ).foregroundStyle(allowed ? Color.primary : Color.secondary.opacity(0.35))
  }
  var body: some View {
    Button {
      month = MomentumMonth.monthStart(selection)
      open.toggle()
    } label: {
      HStack(spacing: 9) {
        Image(systemName: "calendar").foregroundStyle(unset ? Color.secondary : accent)
        Text(unset ? tr("Без срока", "No due date") : MomentumMonth.text(selection, "d MMM yyyy"))
          .foregroundStyle(unset ? Color.secondary : Color.primary).font(
            .system(size: 13, weight: .medium)
          ).lineLimit(1)
        Spacer(minLength: 7)
        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(
          .secondary)
      }.padding(.horizontal, 11).frame(height: 34).frame(minWidth: 125).contentShape(Rectangle())
    }.buttonStyle(.plain).background(
      uiTone.opacity(open ? 0.075 : 0.035), in: RoundedRectangle(cornerRadius: 7)
    )
    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(open ? accent.opacity(0.55) : hairline))
    .accessibilityLabel(title).accessibilityValue(
      unset ? tr("Без срока", "No due date") : MomentumMonth.text(selection, "d MMMM yyyy")
    )
    .momentumPopover(isPresented: $open, arrowEdge: .bottom) { panel }
  }
  var panel: some View {
    VStack(alignment: .leading, spacing: 13) {
      MomentumModalHeader(title: title, close: { open = false }, compact: true)
      HStack(spacing: 8) {
        nav(-1)
        Spacer()
        Text(MomentumMonth.text(month, "LLLL yyyy").capitalized).font(
          .system(size: 15, weight: .semibold))
        Spacer()
        nav(1)
      }
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3)
      {
        ForEach(0..<7, id: \.self) { i in
          Text(
            (momentumIsEnglish()
              ? ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]
              : ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"])[i]
          ).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).frame(height: 20)
        }
        ForEach(MomentumMonth.days(month), id: \.self) { d in
          let same = MomentumMonth.sameMonth(d, month)
          let selected = !unset && c.isDate(d, inSameDayAs: selection)
          let today = c.isDateInToday(d)
          let allowed = valid(d)
          Button {
            pick(d)
          } label: {
            Text(MomentumMonth.text(d, "d")).font(
              .system(size: 12, weight: selected || today ? .semibold : .regular)
            ).monospacedDigit()
              .foregroundStyle(
                selected
                  ? uiTone
                  : (!allowed || !same
                    ? Color.secondary.opacity(0.5) : today ? accent : Color.primary)
              )
              .frame(maxWidth: .infinity, minHeight: 31)
              .background(
                today ? uiTone.opacity(0.05) : Color.clear, in: RoundedRectangle(cornerRadius: 6)
              )
              .overlay(alignment: .bottom) {
                Rectangle().fill(selected ? accent : .clear).frame(height: 2).padding(
                  .horizontal, 4)
              }
              .animation(.easeInOut(duration: 0.18), value: selected)
              .contentShape(Rectangle())
          }.buttonStyle(.plain).disabled(!allowed).help(MomentumMonth.text(d, "EEEE, d MMMM yyyy"))
        }
      }
      Divider()
      HStack(spacing: 6) {
        ForEach([0, 1, 7], id: \.self) { n in
          let d = c.date(byAdding: .day, value: n, to: c.startOfDay(for: Date())) ?? Date()
          Button {
            pick(d)
          } label: {
            Text(
              n == 0
                ? tr("Сегодня", "Today")
                : n == 1 ? tr("Завтра", "Tomorrow") : tr("+ 7 дней", "+ 7 days")
            ).frame(maxWidth: .infinity)
          }
          .buttonStyle(MomentumGlassStyle()).disabled(!valid(d))
        }
      }
      if let onClear {
        Button {
          onClear()
          open = false
        } label: {
          Label(tr("Убрать срок", "Remove due date"), systemImage: "calendar.badge.minus").font(
            .system(size: 12)
          ).foregroundStyle(.secondary)
        }.buttonStyle(.plain).padding(.top, 3)
      }
    }.padding(18).frame(width: 320)
  }
}
enum MomentumMonth {
  static let zone = TimeZone(identifier: "Europe/Berlin") ?? .current
  static var calendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = zone
    c.firstWeekday = 2
    return c
  }
  private static let dayFormatter: DateFormatter = {
    let f = DateFormatter()
    f.calendar = calendar
    f.timeZone = zone
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    f.isLenient = false
    return f
  }()
  static func date(_ key: String) -> Date? { dayFormatter.date(from: key) }
  static func key(_ day: Date) -> String { dayFormatter.string(from: day) }
  static func text(_ day: Date, _ format: String) -> String {
    let f = DateFormatter()
    f.calendar = calendar
    f.timeZone = zone
    f.locale = momentumLocale()
    f.dateFormat = format
    return f.string(from: day)
  }
  static func timestamp(_ s: String?) -> Date? {
    guard let s else { return nil }
    let f = ISO8601DateFormatter()
    if let d = f.date(from: s) { return d }
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.date(from: s)
  }
  static func monthStart(_ d: Date) -> Date {
    calendar.dateInterval(of: .month, for: d)?.start ?? calendar.startOfDay(for: d)
  }
  static func sameMonth(_ a: Date, _ b: Date) -> Bool {
    calendar.isDate(a, equalTo: b, toGranularity: .month)
  }
  static func addingMonth(_ value: Int, to d: Date) -> Date {
    calendar.date(byAdding: .month, value: value, to: d) ?? d
  }
  static func days(_ month: Date) -> [Date] {
    let c = calendar
    let first = monthStart(month)
    let weekday = c.component(.weekday, from: first)
    let offset = (weekday + 5) % 7  // Monday=0
    guard let count = c.range(of: .day, in: .month, for: first)?.count,
      let start = c.date(byAdding: .day, value: -offset, to: first)
    else { return [] }
    let length = ((offset + count + 6) / 7) * 7
    return (0..<length).compactMap { c.date(byAdding: .day, value: $0, to: start) }
  }
  static func eventOccurs(_ r: CalendarRecord, on day: Date) -> Bool {
    let c = calendar
    let k = key(day)
    // Reminders and incomplete drafts are tied to the explicit day only.
    if r.isReminder || r.status == "draft" { return r.eventDate == k }
    if let start = timestamp(r.startAt), let end = timestamp(r.endAt), end > start,
      let interval = c.dateInterval(of: .day, for: day)
    {
      return start < interval.end && end > interval.start
    }
    return r.eventDate == k
  }
  static func selectedStart(_ day: Date) -> Date {
    calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? calendar.startOfDay(for: day)
  }
}
private func ct(_ ru: String, _ en: String) -> String { momentumIsEnglish() ? en : ru }
private let calendarEventColor = accent
private let calendarReminderColor = momentumThemeColor("D5B77E", "946720")
private let calendarTaskColor = momentumThemeColor("98AFC7", "496C9A")
private struct CalendarCreateRequest: Identifiable {
  let id = UUID()
  let event: CalendarRecord?
  let date: Date
  var reminder = false
}
private struct CalendarDayData {
  let date: Date
  let events: [CalendarRecord]
  let tasks: [Entry]
  var appointments: Int { events.filter { !$0.isReminder }.count }
  var reminders: Int { events.count - appointments }
  var total: Int { events.count + tasks.count }
}
struct CalendarScreen: View {
  @ObservedObject var store: Store
  let s: Snapshot
  @ObservedObject var sync: CalendarSync
  var openEntry: ((Entry) -> Void)? = nil
  @State private var displayed: Date? = nil
  @State private var chosen: Date? = nil
  @State private var editor: CalendarCreateRequest?
  @State private var showUnscheduled = false
  private var today: Date { MomentumMonth.date(s.today) ?? Date() }
  private var selected: Date { chosen ?? today }
  private var month: Date { displayed ?? MomentumMonth.monthStart(today) }
  private var allEvents: [CalendarRecord] { s.calendarEvents ?? [] }
  private var tasks: [Entry] { s.entries.filter { $0.kind == "task" && $0.due != nil } }
  private var undated: [CalendarRecord] {
    allEvents.filter { $0.eventDate == nil && MomentumMonth.timestamp($0.startAt) == nil }
  }
  private var selectedData: CalendarDayData { data(selected) }
  private func data(_ day: Date) -> CalendarDayData {
    let events = allEvents.filter { MomentumMonth.eventOccurs($0, on: day) }.sorted { a, b in
      if a.allDay != b.allDay { return a.allDay > b.allDay }
      if a.startAt != b.startAt {
        let lhs = MomentumMonth.timestamp(a.startAt) ?? .distantFuture
        let rhs = MomentumMonth.timestamp(b.startAt) ?? .distantFuture
        if lhs != rhs { return lhs < rhs }
      }
      return a.created == b.created ? a.id < b.id : a.created < b.created
    }
    let tasks = tasks.filter { $0.due == MomentumMonth.key(day) }.sorted(by: entryOrder)
    return CalendarDayData(date: day, events: events, tasks: tasks)
  }
  private func select(_ day: Date) {
    chosen = day
    displayed = MomentumMonth.monthStart(day)
  }
  private func advance(_ offset: Int) {
    let next = MomentumMonth.addingMonth(offset, to: month)
    let currentDay = MomentumMonth.calendar.component(.day, from: selected)
    let days = MomentumMonth.calendar.range(of: .day, in: .month, for: next)?.count ?? 1
    chosen =
      MomentumMonth.calendar.date(byAdding: .day, value: min(currentDay, days) - 1, to: next)
      ?? next
    displayed = next
  }
  private func add(_ reminder: Bool) {
    editor = CalendarCreateRequest(event: nil, date: selected, reminder: reminder)
  }
  private func open(_ record: CalendarRecord) {
    editor = CalendarCreateRequest(event: record, date: selected)
  }
  var body: some View {
    GeometryReader { geo in
      let wide = geo.size.width >= 790
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          HStack(alignment: .center, spacing: 14) {
            Heading(title: L("Календарь"))
            Spacer(minLength: 5)
            Menu {
              Button {
                add(false)
              } label: {
                Label(L("Событие"), systemImage: "calendar.badge.plus")
              }
              Button {
                add(true)
              } label: {
                Label(L("Напоминание"), systemImage: "checklist")
              }
            } label: {
              Label(L("Добавить"), systemImage: "plus")
            }
            .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
            .help(ct("Добавить на выбранный день", "Add to the selected date"))
          }
          if wide {
            HStack(alignment: .top, spacing: 24) {
              monthPanel.frame(maxWidth: .infinity, alignment: .leading)
              agendaPanel.frame(
                width: min(365, max(260, geo.size.width * 0.30)), alignment: .topLeading)
            }
          } else {
            monthPanel
            agendaPanel
          }
          if !undated.isEmpty { unscheduledPanel }
        }
        .padding(geo.size.width < 700 ? 20 : 28)
        .frame(maxWidth: 1120, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.bottom, 12)
      }.momentumScrollEdge()
    }
    .momentumSheet(item: $editor) { request in
      CalendarEditor(
        store: store, event: request.event, newReminder: request.reminder,
        selectedDate: request.date)
    }
  }
  private var monthPanel: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        Text(MomentumMonth.text(month, "LLLL yyyy").capitalized)
          .font(.system(size: 22, weight: .semibold)).tracking(-0.4).lineLimit(1)
          .minimumScaleFactor(0.75)
          .accessibilityAddTraits(.isHeader)
        Spacer(minLength: 3)
        Button(L("Сегодня")) { select(today) }.buttonStyle(MomentumGlassStyle())
        monthButton("chevron.left", help: ct("Предыдущий месяц", "Previous month")) { advance(-1) }
        monthButton("chevron.right", help: ct("Следующий месяц", "Next month")) { advance(1) }
      }
      let days = MomentumMonth.days(month)
      let columns = Array(repeating: GridItem(.flexible(minimum: 24), spacing: 3), count: 7)
      HStack(spacing: 3) {
        ForEach(Array(days.prefix(7)), id: \.self) { day in
          Text(MomentumMonth.text(day, "EE").capitalized)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 23)
        }
      }
      LazyVGrid(columns: columns, spacing: 3) {
        ForEach(days, id: \.self) { day in dayCell(data(day)) }
      }
      HStack(spacing: 13) {
        legend(L("События"), calendarEventColor)
        legend(ct("Напоминания", "Reminders"), calendarReminderColor)
        legend(L("Задачи"), calendarTaskColor)
        Spacer(minLength: 0)
      }.font(.caption).foregroundStyle(.secondary)
        .padding(.top, 3)
    }.padding(16).background(surface.opacity(0.86), in: RoundedRectangle(cornerRadius: 13))
      .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(hairline))
  }
  private func monthButton(_ symbol: String, help: String, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 14)
    }
    .buttonStyle(MomentumGlassStyle()).help(help).accessibilityLabel(help)
  }
  private func legend(_ title: String, _ color: Color) -> some View {
    HStack(spacing: 5) {
      Circle().fill(color).frame(width: 6, height: 6)
      Text(title).lineLimit(1)
    }
  }
  private func dayCell(_ item: CalendarDayData) -> some View {
    let key = MomentumMonth.key(item.date)
    let isCurrent = MomentumMonth.sameMonth(item.date, month)
    let isSelected = key == MomentumMonth.key(selected)
    let isToday = key == MomentumMonth.key(today)
    return Button {
      select(item.date)
    } label: {
      VStack(alignment: .leading, spacing: 7) {
        HStack(spacing: 0) {
          Text(MomentumMonth.text(item.date, "d")).font(
            .system(size: 14, weight: isToday || isSelected ? .semibold : .medium)
          ).monospacedDigit()
            .foregroundStyle(
              isToday
                ? accent : (isCurrent || isSelected ? uiTone.opacity(0.92) : uiTone.opacity(0.36)))
          Spacer(minLength: 0)
          if isToday { Circle().fill(accent).frame(width: 4, height: 4).padding(.trailing, 1) }
        }
        HStack(spacing: 3) {
          if item.appointments > 0 { Circle().fill(calendarEventColor).frame(width: 5, height: 5) }
          if item.reminders > 0 { Circle().fill(calendarReminderColor).frame(width: 5, height: 5) }
          if !item.tasks.isEmpty { Circle().fill(calendarTaskColor).frame(width: 5, height: 5) }
          if item.total > 1 {
            Text(String(item.total)).font(.system(size: 9, weight: .medium)).monospacedDigit()
              .foregroundStyle(.secondary).lineLimit(1).fixedSize(horizontal: true, vertical: false)
          }
          Spacer(minLength: 0)
        }.frame(height: 10)
      }
      .padding(.horizontal, 7).padding(.vertical, 7)
      .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
      .background(
        isSelected ? uiTone.opacity(0.055) : (isCurrent ? uiTone.opacity(0.032) : Color.clear),
        in: RoundedRectangle(cornerRadius: 6)
      )
      .overlay(alignment: .bottom) {
        Rectangle().fill(isSelected ? accent : .clear).frame(height: 2).padding(.horizontal, 5)
      }
      .animation(.easeInOut(duration: 0.18), value: isSelected)
      .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel(MomentumMonth.text(item.date, "EEEE, d MMMM yyyy"))
      .accessibilityValue(
        ct("Записей: ", "Items: ") + String(item.total) + (isToday ? " · " + L("Сегодня") : "")
      )
      .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
  private var agendaPanel: some View {
    let item = selectedData
    return VStack(alignment: .leading, spacing: 13) {
      HStack(alignment: .center) {
        VStack(alignment: .leading, spacing: 4) {
          Text(MomentumMonth.text(item.date, "EEEE").capitalized).font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
          Text(MomentumMonth.text(item.date, "d MMMM")).font(.title2.weight(.semibold)).lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        Spacer(minLength: 2)
        if MomentumMonth.key(item.date) == MomentumMonth.key(today) {
          Text(L("Сегодня")).font(.caption.weight(.medium)).foregroundStyle(accent)
        }
      }
      Line()
      if item.total == 0 {
        VStack(spacing: 12) {
          Image(systemName: "calendar").font(.system(size: 28, weight: .light)).foregroundStyle(
            accent.opacity(0.75))
          Text(ct("День свободен", "Nothing scheduled")).font(.system(size: 16, weight: .medium))
          Text(ct("Добавь событие или напоминание.", "Add an event or reminder.")).font(.caption)
            .foregroundStyle(.secondary).multilineTextAlignment(.center)
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
              Button {
                add(false)
              } label: {
                Label(L("Событие"), systemImage: "plus").fixedSize()
              }.buttonStyle(MomentumGlassStyle())
              Button {
                add(true)
              } label: {
                Label(L("Напоминание"), systemImage: "plus").fixedSize()
              }.buttonStyle(MomentumGlassStyle())
            }
            VStack(spacing: 7) {
              Button {
                add(false)
              } label: {
                Label(L("Событие"), systemImage: "plus").fixedSize()
              }.buttonStyle(MomentumGlassStyle())
              Button {
                add(true)
              } label: {
                Label(L("Напоминание"), systemImage: "plus").fixedSize()
              }.buttonStyle(MomentumGlassStyle())
            }
          }
        }.frame(maxWidth: .infinity, minHeight: 185, alignment: .center)
      } else {
        ForEach(item.events) { record in eventRow(record) }
        if !item.tasks.isEmpty {
          if !item.events.isEmpty { Line() }
          Text(L("Задачи")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
          ForEach(item.tasks) { task in taskRow(task) }
        }
      }
      if item.total > 0 {
        Line()
        HStack(spacing: 12) {
          Button {
            add(false)
          } label: {
            Label(L("Событие"), systemImage: "plus.circle")
          }.buttonStyle(.plain)
          Button {
            add(true)
          } label: {
            Label(L("Напоминание"), systemImage: "plus.circle")
          }.buttonStyle(.plain)
        }.font(.caption.weight(.medium)).foregroundStyle(accent)
      }
    }.padding(16).frame(maxWidth: .infinity, alignment: .topLeading)
      .background(surface.opacity(0.86), in: RoundedRectangle(cornerRadius: 13))
      .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(hairline))
  }
  private func recordTime(_ e: CalendarRecord) -> String {
    if e.status == "draft" { return L("Нужно уточнить время") }
    if e.allDay != 0 { return L("Весь день") }
    guard let start = MomentumMonth.timestamp(e.startAt) else {
      return e.isReminder ? L("Без срока") : L("Нужно уточнить время")
    }
    if e.isReminder { return MomentumMonth.text(start, "HH:mm") }
    guard let end = MomentumMonth.timestamp(e.endAt) else {
      return MomentumMonth.text(start, "HH:mm")
    }
    let startText =
      MomentumMonth.key(start) == MomentumMonth.key(selected)
      ? MomentumMonth.text(start, "HH:mm") : MomentumMonth.text(start, "d MMM, HH:mm")
    let endText =
      MomentumMonth.key(end) == MomentumMonth.key(selected)
      ? MomentumMonth.text(end, "HH:mm") : MomentumMonth.text(end, "d MMM, HH:mm")
    return startText + "–" + endText
  }
  private func eventRow(_ e: CalendarRecord) -> some View {
    let color = e.isReminder ? calendarReminderColor : calendarEventColor
    return Button {
      open(e)
    } label: {
      HStack(alignment: .top, spacing: 9) {
        RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 3, height: 33)
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 4) {
            Image(systemName: e.isReminder ? "checklist" : "calendar").font(
              .caption2.weight(.medium)
            ).foregroundStyle(color)
            Text(recordTime(e)).font(.caption).foregroundStyle(
              e.status == "draft" ? .orange : .secondary
            ).lineLimit(2)
          }
          Text(e.title).font(.system(size: 13, weight: .medium)).lineLimit(2).fixedSize(
            horizontal: false, vertical: true)
          if !e.body.isEmpty {
            Text(e.body).font(.caption).foregroundStyle(.secondary).lineLimit(1)
          }
        }
        Spacer(minLength: 2)
        Image(systemName: e.status == "synced" ? "checkmark.icloud" : "chevron.right").font(
          .system(size: 10, weight: .medium)
        )
        .foregroundStyle(e.status == "synced" ? color : .secondary)
      }.frame(maxWidth: .infinity, alignment: .leading).padding(7).background(
        uiTone.opacity(0.032), in: RoundedRectangle(cornerRadius: 6)
      )
      .contentShape(Rectangle())
    }.buttonStyle(.plain).help(
      e.status == "synced"
        ? ct("Синхронизировано с Apple", "Synced with Apple")
        : e.status == "ready" ? L("Ожидает синхронизации") : L("Черновик"))
  }
  @ViewBuilder private func taskRow(_ task: Entry) -> some View {
    let row = HStack(spacing: 8) {
      Image(systemName: task.done ? "checkmark.circle.fill" : "circle").foregroundStyle(
        calendarTaskColor)
      Text(task.title).font(.system(size: 13, weight: .medium)).strikethrough(task.done).lineLimit(
        2)
      Spacer(minLength: 2)
      if openEntry != nil {
        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
      }
    }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(
      uiTone.opacity(0.032), in: RoundedRectangle(cornerRadius: 6))
    if let openEntry {
      Button {
        openEntry(task)
      } label: {
        row
      }.buttonStyle(.plain)
    } else {
      row
    }
  }
  private var unscheduledPanel: some View {
    DisclosureGroup(isExpanded: $showUnscheduled) {
      VStack(spacing: 8) { ForEach(undated) { record in eventRow(record) } }.padding(.top, 10)
    } label: {
      HStack {
        Text(ct("Без даты", "Unscheduled")).font(.headline)
        Text(String(undated.count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      }
    }.padding(15).background(surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 10)).overlay(
      RoundedRectangle(cornerRadius: 10).strokeBorder(hairline))
  }
}

struct CalendarIntegrationSettings: View {
  @ObservedObject var store: Store
  @ObservedObject var sync: CalendarSync
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          VStack(alignment: .leading, spacing: 5) {
            Text(L("Системный календарь")).font(.headline)
            Text(
              sync.granted
                ? L("Выбери свой личный календарь iCloud для синхронизации с iPhone.")
                : L("Momentum попросит доступ к календарям только при подключении.")
            ).font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          if !sync.granted {
            Button(L("Подключить")) { Task { await sync.request() } }.buttonStyle(
              MomentumPrimaryStyle())
          }
        }
        if sync.granted {
          MomentumDropdown(
            title: L("Календарь"), selection: $sync.selected,
            items: [("", L("Выбери календарь"))]
              + sync.calendars.map { ($0.id, $0.title + " · " + $0.source) }, showsLabel: true
          ).onChange(of: sync.selected) { _, _ in sync.saveSettings() }
          Toggle(L("Синхронизировать готовые события автоматически"), isOn: $sync.automatic)
            .toggleStyle(.switch).disabled(sync.selected.isEmpty).onChange(of: sync.automatic) {
              _, _ in
              sync.saveSettings()
              Task { await sync.syncPending(store) }
            }
          Text(
            L(
              "События добавляются, пока Momentum работает на Mac. Если выбран iCloud и синхронизация включена на iPhone, они появятся там."
            )
          ).font(.caption).foregroundStyle(.secondary)
          Button(L("Синхронизировать сейчас")) {
            Task { await sync.syncPending(store, manual: .events) }
          }.buttonStyle(MomentumGlassStyle()).disabled(sync.selected.isEmpty || sync.busy)
        }
        if let error = sync.error { Text(error).font(.caption).foregroundStyle(.orange) }
      }.padding(20).background(surface, in: RoundedRectangle(cornerRadius: 15)).overlay(
        RoundedRectangle(cornerRadius: 15).stroke(hairline))
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          VStack(alignment: .leading, spacing: 5) {
            Text(L("Apple Напоминания")).font(.headline)
            Text(
              sync.remindersGranted
                ? L("Выбери список iCloud для напоминаний на iPhone.")
                : L("Разрешение потребуется только при подключении.")
            ).font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          if !sync.remindersGranted {
            Button(L("Подключить")) { Task { await sync.requestReminders() } }.buttonStyle(
              MomentumPrimaryStyle())
          }
        }
        if sync.remindersGranted {
          MomentumDropdown(
            title: L("Список"), selection: $sync.reminderSelected,
            items: [("", L("Выбери список"))]
              + sync.reminderLists.map { ($0.id, $0.title + " · " + $0.source) }, showsLabel: true
          ).onChange(of: sync.reminderSelected) { _, _ in sync.saveSettings() }
          Toggle(L("Синхронизировать напоминания автоматически"), isOn: $sync.reminderAutomatic)
            .toggleStyle(.switch).disabled(sync.reminderSelected.isEmpty).onChange(
              of: sync.reminderAutomatic
            ) { _, _ in
              sync.saveSettings()
              Task { await sync.syncPending(store) }
            }
          Button(L("Синхронизировать сейчас")) {
            Task { await sync.syncPending(store, manual: .reminders) }
          }.buttonStyle(MomentumGlassStyle()).disabled(sync.reminderSelected.isEmpty || sync.busy)
        }
      }.padding(20).background(surface, in: RoundedRectangle(cornerRadius: 15)).overlay(
        RoundedRectangle(cornerRadius: 15).stroke(hairline))

    }.onAppear { sync.updateStatus() }
  }
}
struct CalendarEditor: View {
  @ObservedObject var store: Store
  let event: CalendarRecord?
  var newReminder = false
  var selectedDate = Date()
  var reminder: Bool { event?.isReminder ?? newReminder }
  var readOnly: Bool { event?.status == "synced" }
  @Environment(\.dismiss) var dismiss
  @State private var title = ""
  @State private var notes = ""
  @State private var start = Date()
  @State private var end = Date().addingTimeInterval(3600)
  @State private var allDay = false
  @State private var hasDate = true
  @State private var busy = false
  @State private var error: String?
  private var valid: Bool {
    !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && (reminder
        || (allDay
          ? MomentumMonth.calendar.startOfDay(for: end)
            >= MomentumMonth.calendar.startOfDay(for: start) : end > start))
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 5) {
          Text(reminder ? L("Напоминание") : (event == nil ? L("Новое событие") : L("Событие")))
            .font(.system(size: 27, weight: .semibold)).tracking(-0.6)
          Text(MomentumMonth.text(start, "EEEE, d MMMM yyyy").capitalized).font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        if readOnly {
          Label(ct("Синхронизировано", "Synced"), systemImage: "checkmark.icloud").font(.caption)
            .foregroundStyle(accent)
        }
        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark").font(.system(size: 12, weight: .medium))
        }.buttonStyle(MomentumGlassStyle()).keyboardShortcut(.cancelAction).disabled(busy)
      }
      Line()
      if readOnly {
        Text(title).font(.headline)
        if hasDate {
          Text(
            allDay
              ? L("Весь день")
              : MomentumMonth.text(start, "d MMM, HH:mm")
                + (reminder ? "" : "–" + MomentumMonth.text(end, "d MMM, HH:mm"))
          ).font(.subheadline)
        } else {
          Text(L("Без срока")).font(.caption).foregroundStyle(.secondary)
        }
        if !notes.isEmpty {
          ScrollView {
            Text(notes).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
          }.frame(maxHeight: 150)
        }
        Text(
          ct(
            "Эта запись уже передана в Apple. Изменения вносятся в системном приложении.",
            "This item has been synced to Apple. Make changes in the system app.")
        ).font(.caption).foregroundStyle(.secondary)
      } else {
        TextField(reminder ? L("Название напоминания") : L("Название события"), text: $title)
          .textFieldStyle(.roundedBorder)
        if reminder { Toggle(L("Указать срок"), isOn: $hasDate) }
        if !reminder || hasDate {
          Toggle(L("Весь день"), isOn: $allDay)
          HStack {
            Text(reminder ? L("Срок выполнения") : L("Начало")).foregroundStyle(.secondary)
            Spacer()
            MomentumDateField(
              title: reminder ? L("Срок выполнения") : L("Начало"), selection: $start
            ).frame(width: 160)
            if !allDay {
              DatePicker("", selection: $start, displayedComponents: .hourAndMinute).labelsHidden()
            }
          }
          .onChange(of: start) { old, new in
            if !reminder && end < new {
              end = new.addingTimeInterval(max(3600, end.timeIntervalSince(old)))
            } else if !reminder && !allDay && end == new {
              end = new.addingTimeInterval(3600)
            }
          }
        }
        if !reminder {
          HStack {
            Text(L("Конец")).foregroundStyle(.secondary)
            Spacer()
            MomentumDateField(title: L("Конец"), selection: $end, minimum: start).frame(width: 160)
            if !allDay {
              DatePicker("", selection: $end, displayedComponents: .hourAndMinute).labelsHidden()
            }
          }
        }
        Text(L("Описание")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
        TextEditor(text: $notes).scrollContentBackground(.hidden).frame(height: 100)
          .padding(7).background(uiTone.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        if let error { Text(error).font(.caption).foregroundStyle(.orange) }
      }
      HStack {
        Spacer()
        Button(readOnly ? ct("Закрыть", "Close") : L("Отмена")) { dismiss() }.buttonStyle(
          MomentumGlassStyle()
        ).disabled(busy)
        if !readOnly {
          Button(L("Сохранить")) { save() }.buttonStyle(MomentumPrimaryStyle()).disabled(
            !valid || busy)
        }
      }
    }.padding(28).frame(width: 510)
      .environment(\.timeZone, MomentumMonth.zone)
      .onAppear { prepare() }
  }
  private func prepare() {
    if let e = event {
      title = e.title
      notes = e.body
      allDay = e.allDay != 0
      hasDate = e.eventDate != nil || e.startAt != nil || e.status == "draft"
      start =
        MomentumMonth.timestamp(e.startAt) ?? e.eventDate.flatMap(MomentumMonth.date).map(
          MomentumMonth.selectedStart) ?? MomentumMonth.selectedStart(selectedDate)
      if let d = MomentumMonth.timestamp(e.endAt) {
        end = allDay ? (MomentumMonth.calendar.date(byAdding: .day, value: -1, to: d) ?? d) : d
      } else {
        end = start.addingTimeInterval(3600)
      }
    } else {
      start = MomentumMonth.selectedStart(selectedDate)
      end = start.addingTimeInterval(3600)
    }
  }
  private func save() {
    guard valid, !busy, !readOnly else { return }
    let cal = MomentumMonth.calendar
    let fmt = ISO8601DateFormatter()
    let a = allDay ? cal.startOfDay(for: start) : start
    let b =
      allDay
      ? cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: end))
        ?? a.addingTimeInterval(86400) : end
    var payload: [String: Any] = [
      "title": title.trimmingCharacters(in: .whitespacesAndNewlines), "body": notes,
      "record_kind": reminder ? "reminder" : "calendar", "all_day": allDay,
    ]
    if reminder {
      payload["all_day"] = hasDate && allDay
      if hasDate {
        payload["event_date"] = MomentumMonth.key(a)
        payload["start_at"] = allDay ? NSNull() : fmt.string(from: a) as Any
      } else {
        payload["start_at"] = NSNull()
        payload["event_date"] = NSNull()
      }
    } else {
      payload["start_at"] = fmt.string(from: a)
      payload["end_at"] = fmt.string(from: b)
    }
    busy = true
    error = nil
    Task {
      defer { busy = false }
      if await store.mutate(
        event.map { "calendar/" + $0.id } ?? "calendar", event == nil ? "POST" : "PATCH", payload)
      {
        dismiss()
      } else {
        error = store.error ?? ct("Не удалось сохранить запись.", "Couldn't save the item.")
      }
    }
  }
}
