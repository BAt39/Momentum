import SwiftUI

struct RecurringDay: Codable, Identifiable {
  let day: String
  let status: String
  let entryId: String?
  var id: String { day }
}
struct RecurringTask: Codable, Identifiable {
  let id: String
  let title: String
  let target: String
  let body: String
  let project: String?
  let priority: Int
  let startDate: String
  let endDate: String
  let stoppedDate: String?
  let days: [RecurringDay]
  let completedCount: Int
  let missedCount: Int
  let active: Bool
}
private func R(_ ru: String, _ en: String) -> String { momentumIsEnglish() ? en : ru }

struct RecurringTasksPanel: View {
  @ObservedObject var store: Store
  let snapshot: Snapshot
  @State private var expanded = false
  @State private var stopping: RecurringTask?
  private var all: [RecurringTask] { snapshot.recurringTasks ?? [] }
  private var visible: [RecurringTask] { expanded ? all : all.filter(\.active) }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .center) {
        Image(systemName: "repeat").font(.system(size: 16, weight: .medium)).foregroundStyle(accent)
        VStack(alignment: .leading, spacing: 3) {
          Text(R("Повторяющиеся задачи", "Recurring tasks")).font(
            .system(size: 15, weight: .semibold))
          Text(
            R("Повторение настраивается в редакторе задачи.", "Set repeats from any task editor.")
          ).font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        if all.contains(where: { !$0.active }) {
          Button {
            expanded.toggle()
          } label: {
            Text(expanded ? R("Активные", "Active") : R("История", "History"))
          }.buttonStyle(MomentumGlassStyle())
        }
      }
      if !visible.isEmpty {
        ForEach(visible) { rule in
          Divider().overlay(hairline)
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 7) {
                Text(rule.title).font(.system(size: 14, weight: .semibold))
                if !rule.target.isEmpty {
                  Text(rule.target).font(.system(size: 11, weight: .medium)).foregroundStyle(accent)
                    .padding(.horizontal, 7).padding(.vertical, 3).background(
                      accent.opacity(0.10), in: Capsule())
                }
              }
              Text(
                "\(ruDate(parseDay(rule.startDate),"d MMM")) – \(ruDate(parseDay(rule.stoppedDate ?? rule.endDate),"d MMM"))"
              ).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if rule.active {
              Button {
                stopping = rule
              } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 22)
              }.buttonStyle(.plain).help(R("Остановить повторение", "Stop repeating"))
            } else {
              Text(R("Завершено", "Ended")).foregroundStyle(.secondary).font(.caption)
            }
          }
          HStack(spacing: 15) {
            Label(
              "\(rule.completedCount) " + R("выполнено", "done"),
              systemImage: "checkmark.circle.fill"
            ).foregroundStyle(accent)
            Label("\(rule.missedCount) " + R("пропущено", "missed"), systemImage: "xmark.circle")
              .foregroundStyle(Color(hex: "C78C89"))
            Spacer()
            Text("\(rule.completedCount)/\(rule.days.count)").monospacedDigit().foregroundStyle(
              .secondary)
          }.font(.caption)
          LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 20, maximum: 20), spacing: 5)],
            alignment: .leading, spacing: 5
          ) {
            ForEach(rule.days) { d in
              ZStack {
                RoundedRectangle(cornerRadius: 4).fill(fill(d.status))
                if d.status == "done" {
                  Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color(hex: "14201A"))
                } else if d.status == "missed" {
                  Image(systemName: "xmark").font(.system(size: 8, weight: .medium))
                    .foregroundStyle(Color(hex: "D4A09D"))
                } else if d.day == snapshot.today {
                  RoundedRectangle(cornerRadius: 4).strokeBorder(accent, lineWidth: 1)
                }
              }.frame(width: 20, height: 20)
                .help(ruDate(parseDay(d.day), "d MMM yyyy") + " · " + dayLabel(d.status))
                .accessibilityLabel(ruDate(parseDay(d.day), "d MMM") + " " + dayLabel(d.status))
            }
          }
        }
      }
    }.padding(15)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 11))
      .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(hairline))
      .momentumConfirmation(
        R("Остановить повторение?", "Stop this repeating task?"),
        isPresented: Binding(get: { stopping != nil }, set: { if !$0 { stopping = nil } }),
        message: R(
          "История сохранится. Новые дни больше не появятся.",
          "History is kept; no new days will be created."), confirm: R("Остановить", "Stop")
      ) {
        if let id = stopping?.id { Task { _ = await store.mutate("recurring/" + id, "DELETE") } }
        stopping = nil
      }

  }
  private func fill(_ status: String) -> Color {
    switch status {
    case "done": return accent
    case "missed": return Color(hex: "513336")
    case "pending": return accent.opacity(0.12)
    default: return uiTone.opacity(0.065)
    }
  }
  private func dayLabel(_ status: String) -> String {
    switch status {
    case "done": return R("Выполнено", "Done")
    case "missed": return R("Не выполнено", "Missed")
    case "pending": return R("Сегодня", "Today")
    default: return R("Запланировано", "Scheduled")
    }
  }
}

struct RecurringTaskEditor: View {
  @ObservedObject var store: Store
  let projects: [Project]
  let today: String
  @Environment(\.dismiss) private var dismiss
  @State private var title = ""
  @State private var target = ""
  @State private var project = ""
  @State private var priority = 3
  @State private var start: Date
  @State private var end: Date
  @State private var busy = false
  init(store: Store, projects: [Project], today: String) {
    self.store = store
    self.projects = projects
    self.today = today
    let date = parseDay(today)
    _start = State(initialValue: date)
    _end = State(initialValue: Calendar.current.date(byAdding: .day, value: 29, to: date) ?? date)
  }
  private var count: Int {
    max(
      0,
      (Calendar.current.dateComponents(
        [.day], from: Calendar.current.startOfDay(for: start),
        to: Calendar.current.startOfDay(for: end)
      ).day ?? 0) + 1)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      Heading(
        title: R("Ежедневное повторение", "Daily repeat"),
        subtitle: R(
          "Создаёт одну задачу на день, пока не закончится период.",
          "Creates one task each day for the chosen period."))
      Line()
      VStack(alignment: .leading, spacing: 6) {
        Text(R("Задача", "Task")).font(.caption).foregroundStyle(.secondary)
        TextField(R("Например, отжимания", "e.g. Push-ups"), text: $title).textFieldStyle(
          .roundedBorder)
      }
      VStack(alignment: .leading, spacing: 6) {
        Text(R("Норма на день (необязательно)", "Daily target (optional)")).font(.caption)
          .foregroundStyle(.secondary)
        TextField(R("10 раз", "10 reps"), text: $target).textFieldStyle(.roundedBorder)
      }
      HStack {
        MomentumDateField(title: R("Начало", "Start"), selection: $start, minimum: parseDay(today))
        Spacer()
        MomentumDateField(title: R("До", "End"), selection: $end, minimum: start)
      }.onChange(of: start) { _, v in if end < v { end = v } }
      HStack {
        Text(R("Период", "Period")).foregroundStyle(.secondary)
        Spacer()
        Text("\(count) " + R("дн.", "days")).monospacedDigit().foregroundStyle(accent)
      }
      MomentumDropdown(
        title: L("Проект"), selection: $project,
        items: [("", L("Без проекта"))] + projects.map { ($0.id, $0.name) }, showsLabel: true)
      HStack {
        Text(L("Приоритет")).foregroundStyle(.secondary)
        Spacer()
        PriorityPicker(value: $priority)
      }
      Text(
        R(
          "Невыполненный день закрывается автоматически после полуночи. Он не переносится на завтра, а остаётся в истории.",
          "An unfinished day closes automatically after midnight. It stays in history instead of carrying over."
        )
      ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Line()
      HStack {
        Button(L("Отмена")) { dismiss() }.buttonStyle(MomentumGlassStyle())
        Spacer()
        Button {
          busy = true
          Task {
            let ok = await store.mutate(
              "recurring", "POST",
              [
                "title": title, "target": target, "start_date": dayString(start),
                "end_date": dayString(end), "project": project, "priority": priority,
              ])
            busy = false
            if ok { dismiss() }
          }
        } label: {
          Label(R("Создать", "Create"), systemImage: "repeat")
        }.buttonStyle(MomentumPrimaryStyle()).disabled(
          busy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || count < 1
            || count > 366)
      }
    }.padding(25).frame(width: 460).background(ink)
  }
}
