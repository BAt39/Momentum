import AppKit
import SwiftUI

private func historyCopy(_ ru: String, _ en: String) -> String { momentumIsEnglish() ? en : ru }

struct ProjectVersion: Codable, Identifiable {
  let id: String
  let projectId: String
  let label: String
  let title: String
  let description: String
  let created: String
}
struct HistoryValue: Codable {
  let title: String?
  let body: String?
  let kind: String?
  let project: String?
  let versionId: String?
  let due: String?
  let completed: String?
  let deletedAt: String?
  let activeVersion: String?
  let label: String?
  let description: String?
  let file: String?
  let name: String?
  let color: String?
  let priority: Int?
}
struct ProjectEvent: Codable, Identifiable {
  let id: String
  let projectId: String
  let versionId: String?
  let entryId: String?
  let action: String
  let title: String
  let created: String
  let before: HistoryValue?
  let after: HistoryValue?
}
struct HistoryPage: Codable {
  let versions: [ProjectVersion]
  let events: [ProjectEvent]
  let hasMore: Bool
}
struct ProjectHistorySheet: View {
  @ObservedObject var store: Store
  let projectID: String
  var openEntry: (Entry) -> Void
  @Environment(\.dismiss) var dismiss
  @State var selected: String?
  @State var tab = "versions"
  @State var page: HistoryPage?
  @State var events: [ProjectEvent] = []
  @State var showNew = false
  @State var fetching = false
  var project: Project? { store.project(projectID) }
  var versions: [ProjectVersion] {
    (store.snapshot?.versions ?? []).filter { $0.projectId == projectID }
  }
  var active: String? { project?.activeVersion }
  var current: ProjectVersion? {
    selected == "unassigned" ? nil : versions.first { $0.id == selected } ?? versions.last
  }
  var unassigned: [Entry] {
    (store.snapshot?.entries ?? []).filter { $0.project == projectID && $0.versionId == nil }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        VStack(alignment: .leading, spacing: 5) {
          Text(project?.name ?? L("Проект")).font(.title2.weight(.semibold))
          Text(L("Версии и история")).font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Button {
          showNew = true
        } label: {
          Label(L("Новая версия"), systemImage: "plus")
        }.buttonStyle(MomentumPrimaryStyle())
        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark")
        }.buttonStyle(MomentumGlassStyle()).buttonBorderShape(.circle).keyboardShortcut(
          .cancelAction)
      }.padding(22)
      Line()
      ScrollView {
        VStack(alignment: .leading, spacing: 22) {
          MomentumTabs(
            selection: $tab,
            items: [("versions", L("Версии")), ("history", L("История изменений"))])
          if tab == "versions" { versionContent } else { historyContent }
        }.padding(24)
      }.momentumScrollEdge()
    }.frame(width: 840, height: 640).background(ink)
      .onAppear {
        selected = active ?? versions.last?.id
        Task { await fetch(reset: true) }
      }
      .momentumSheet(isPresented: $showNew) {
        NewVersionEditor(
          store: store, projectID: projectID,
          created: { id in
            selected = id
            tab = "versions"
            Task { await fetch(reset: true) }
          })
      }
      .onChange(of: tab) { _, _ in Task { await fetch(reset: true) } }
  }
  var versionContent: some View {
    VStack(alignment: .leading, spacing: 19) {
      HStack(alignment: .top, spacing: 12) {
        VStack(alignment: .leading, spacing: 5) {
          Text(historyCopy("Активная версия", "Active version")).font(.caption).foregroundStyle(
            .secondary)
          Text(versions.first { $0.id == active }?.label ?? "—").font(.title2.weight(.semibold))
          Text(
            historyCopy(
              "Новые записи из приложения и Telegram попадают сюда. Другую версию можно выбрать в редакторе или указать «версия: 0.9.42».",
              "New app and Telegram captures go here. Choose another version in the editor or specify version: 0.9.42."
            )
          ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 12)
      }.padding(16).background(surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hairline))
      if versions.isEmpty && unassigned.isEmpty {
        EmptyWorkspace(
          title: L("Нет версий"), symbol: "tag",
          detail: L("Создай первую версию. Новые записи автоматически попадут в активную версию.")
        ).frame(minHeight: 340)
      } else {
        HStack {
          Text(L("Линия версий")).font(.headline)
          Spacer()
          Button {
            selected = "unassigned"
          } label: {
            Label(
              historyCopy("Без версии", "Unassigned") + " · " + String(unassigned.count),
              systemImage: "tray")
          }.buttonStyle(MomentumGlassStyle())
        }
        ScrollView(.horizontal, showsIndicators: true) {
          HStack(spacing: 0) {
            ForEach(Array(versions.enumerated()), id: \.element.id) { i, v in
              Button {
                selected = v.id
              } label: {
                VStack(spacing: 7) {
                  ZStack {
                    Circle().stroke(v.id == active ? accent : uiTone.opacity(0.27), lineWidth: 1.6)
                      .frame(width: 18, height: 18)
                    if v.id == selected { Circle().fill(accent).frame(width: 9, height: 9) }
                  }
                  Text(v.label).font(.subheadline.weight(.semibold)).lineLimit(1)
                  Text(ruDate(parseDay(String(v.created.prefix(10))), "d MMM")).font(.caption2)
                    .foregroundStyle(.secondary)
                }.frame(width: 100, height: 65).contentShape(Rectangle())
              }.buttonStyle(.plain)
              if i < versions.count - 1 {
                Rectangle().fill(accent.opacity(0.35)).frame(width: 33, height: 1.5).offset(y: -20)
              }
            }
          }.padding(.vertical, 4)
        }
        Line()
        if selected == "unassigned" {
          Text(historyCopy("Записи без версии", "Unassigned records")).font(
            .title2.weight(.semibold))
          if unassigned.isEmpty {
            Text(historyCopy("Нет записей без версии.", "No unassigned records.")).foregroundStyle(
              .secondary)
          }
          ForEach(unassigned) { e in
            HStack {
              EntryRow(store: store, entry: e, onEdit: { openEntry(e) })
              if let active {
                Button {
                  Task {
                    _ = await store.mutate("entries/" + e.id, "PATCH", ["version_id": active])
                    await fetch(reset: true)
                  }
                } label: {
                  Label(historyCopy("В активную", "Assign active"), systemImage: "tag")
                }.buttonStyle(MomentumGlassStyle())
              }
            }
            Line()
          }
        } else if let v = current {
          HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
              Text(v.label).font(.system(size: 31, weight: .semibold, design: .monospaced))
              if !v.title.isEmpty { Text(v.title).font(.title3) }
              Text(ruDate(parseDay(String(v.created.prefix(10))), "d MMMM yyyy")).foregroundStyle(
                .secondary
              ).font(.caption)
            }
            Spacer()
            if active == v.id {
              Label(L("Активная"), systemImage: "checkmark.circle.fill").foregroundStyle(accent)
            } else {
              Button(L("Сделать активной")) {
                Task {
                  _ = await store.mutate(
                    "projects/" + projectID + "/active-version", "POST", ["version_id": v.id])
                  await fetch(reset: true)
                }
              }.buttonStyle(MomentumGlassStyle())
            }
          }
          if !v.description.isEmpty {
            Text(v.description).textSelection(.enabled).foregroundStyle(.secondary)
          }
          let es = (store.snapshot?.entries ?? []).filter { $0.versionId == v.id }
          HStack(spacing: 25) {
            Text(LT("{0} записей", ["\(es.count)"])).font(.headline)
            Text(LT("{0} задач выполнено", ["\(es.filter{$0.kind=="task" && $0.done}.count)"]))
              .font(.subheadline).foregroundStyle(.secondary)
          }
          if es.isEmpty { Text(L("Записей в этой версии пока нет.")).foregroundStyle(.secondary) }
          ForEach(es) { e in
            EntryRow(store: store, entry: e, onEdit: { openEntry(e) })
            Line()
          }
        }
      }
    }
  }
  var historyContent: some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack {
        Text(L("Изменения")).font(.title3.weight(.semibold))
        Spacer()
        Button {
          Task { await fetch(reset: true) }
        } label: {
          Image(systemName: "arrow.clockwise")
        }.buttonStyle(MomentumGlassStyle()).help(L("Обновить"))
      }
      if events.isEmpty {
        EmptyWorkspace(
          title: L("История пока пуста"), symbol: "clock.arrow.circlepath",
          detail: L("Изменения записываются с момента подключения журнала.")
        ).frame(minHeight: 290)
      }
      ForEach(Array(events.enumerated()), id: \.element.id) { i, e in
        HStack(alignment: .top, spacing: 14) {
          VStack(spacing: 0) {
            Circle().fill(eventColor(e.action)).frame(width: 10, height: 10).padding(.top, 6)
            if i < events.count - 1 {
              Rectangle().fill(uiTone.opacity(0.12)).frame(width: 1).frame(maxHeight: .infinity)
            }
          }.frame(width: 13)
          VStack(alignment: .leading, spacing: 6) {
            HStack {
              Text(actionLabel(e.action)).font(.caption.weight(.semibold)).foregroundStyle(
                eventColor(e.action))
              Spacer()
              Text(String(e.created.prefix(16)).replacingOccurrences(of: "T", with: " ")).font(
                .caption.monospacedDigit()
              ).foregroundStyle(.secondary)
            }
            Text(e.title).font(.body.weight(.medium)).lineLimit(2)
            if let vid = e.versionId, let v = versions.first(where: { $0.id == vid }) {
              Label(v.label, systemImage: "tag").font(.caption).foregroundStyle(.secondary)
            }
            if let before = e.before, let after = e.after { eventDetails(before, after) }
            if let f = e.after?.file {
              Label(f, systemImage: "paperclip").font(.caption).foregroundStyle(.secondary)
            }
            if let id = e.entryId, let entry = store.snapshot?.entries.first(where: { $0.id == id })
            {
              Button(L("Открыть запись")) { openEntry(entry) }.buttonStyle(.plain).font(.caption)
                .foregroundStyle(accent)
            }
          }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 17)
        }
      }
      if page?.hasMore == true {
        Button(L("Показать ещё")) { Task { await fetch(reset: false) } }.buttonStyle(
          MomentumGlassStyle()
        ).disabled(fetching)
      }
      Text(
        L(
          "Журнал содержит реальные изменения после включения истории. Старые события не выдумываются."
        )
      ).font(.caption2).foregroundStyle(.secondary)
    }
  }
  @ViewBuilder func eventDetails(_ a: HistoryValue, _ b: HistoryValue) -> some View {
    if a.title != b.title && a.title != nil && b.title != nil {
      HStack(alignment: .top, spacing: 6) {
        Text(a.title ?? "").strikethrough().foregroundStyle(.secondary)
        Image(systemName: "arrow.right")
        Text(b.title ?? "")
      }.font(.caption)
    }
    if a.body != b.body && (a.body != nil || b.body != nil) {
      DisclosureGroup(L("Текст изменён")) {
        VStack(alignment: .leading, spacing: 7) {
          Text(L("Было")).font(.caption2).foregroundStyle(.secondary)
          Text(a.body ?? "—").font(.caption).textSelection(.enabled)
          Text(L("Стало")).font(.caption2).foregroundStyle(accent)
          Text(b.body ?? "—").font(.caption).textSelection(.enabled)
        }.padding(9)
      }.font(.caption)
    }
    if a.due != b.due && (a.due != nil || b.due != nil) {
      Text(L("Срок: ") + (a.due ?? "—") + " → " + (b.due ?? "—")).font(.caption).foregroundStyle(
        .secondary)
    }
    if a.priority != b.priority && a.priority != nil && b.priority != nil {
      Text(LT("Приоритет: {0} → {1}", ["\(a.priority ?? 3)", "\(b.priority ?? 3)"])).font(.caption)
        .foregroundStyle(.secondary)
    }
    if a.kind != b.kind && a.kind != nil && b.kind != nil {
      Text(L("Тип: ") + label(a.kind ?? "") + " → " + label(b.kind ?? "")).font(.caption)
        .foregroundStyle(.secondary)
    }
    if a.versionId != b.versionId && (a.versionId != nil || b.versionId != nil) {
      let from = versions.first(where: { $0.id == a.versionId })?.label ?? "—"
      let to = versions.first(where: { $0.id == b.versionId })?.label ?? "—"
      Text(LT("Версия: {0} → {1}", ["\(from)", "\(to)"])).font(.caption).foregroundStyle(.secondary)
    }
  }
  func actionLabel(_ s: String) -> String {
    [
      "version_created": L("Новая версия"), "version_activated": L("Версия активирована"),
      "entry_created": L("Новая запись"), "edited": L("Изменено"), "completed": L("Выполнено"),
      "reopened": L("Возвращено"), "version_changed": L("Сменили версию"),
      "moved_in": L("Добавлено в проект"), "moved_out": L("Перенесено"), "trashed": L("В корзину"),
      "restored": L("Восстановлено"), "attachment_added": L("Вложение"),
      "project_created": L("Создан проект"), "project_edited": L("Изменение проекта"),
    ][s] ?? s
  }
  func eventColor(_ s: String) -> Color {
    ["completed", "entry_created", "version_created", "restored"].contains(s)
      ? accent : s == "trashed" ? .red.opacity(0.75) : uiTone.opacity(0.55)
  }
  func fetch(reset: Bool) async {
    if fetching { return }
    fetching = true
    defer { fetching = false }
    do {
      let d = try await store.request(
        "projects/" + projectID + "/history?offset=" + String(reset ? 0 : events.count))
      let p = try store.decoder.decode(HistoryPage.self, from: d)
      page = p
      if reset { events = p.events } else { events.append(contentsOf: p.events) }
    } catch { store.error = error.localizedDescription }
  }
}
struct NewVersionEditor: View {
  @ObservedObject var store: Store
  let projectID: String
  var created: (String) -> Void
  @Environment(\.dismiss) var dismiss
  @State var name = ""
  @State var title = ""
  @State var notes = ""
  @State var saving = false
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      MomentumModalHeader(
        title: L("Новая версия"),
        subtitle: L("Она станет активной. Новые записи проекта будут относиться к этой версии."),
        close: { dismiss() }, disabled: saving)
      TextField(L("Версия, например 0.6.0"), text: $name).textFieldStyle(.roundedBorder)
      TextField(L("Название выпуска"), text: $title).textFieldStyle(.roundedBorder)
      TextEditor(text: $notes).scrollContentBackground(.hidden).frame(height: 100).padding(7)
        .background(uiTone.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
      HStack {
        Spacer()
        Button(L("Отмена")) { dismiss() }.buttonStyle(MomentumGlassStyle()).disabled(saving)
        Button(L("Создать")) { save() }.buttonStyle(MomentumPrimaryStyle()).disabled(
          name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
      }
    }.padding(28).frame(width: 490)
  }
  func save() {
    saving = true
    Task {
      defer { saving = false }
      do {
        let d = try await store.request(
          "projects/" + projectID + "/versions", method: "POST",
          data: ["label": name, "title": title, "description": notes])
        let v = try store.decoder.decode(ProjectVersion.self, from: d)
        await store.refresh()
        dismiss()
        created(v.id)
      } catch { store.error = error.localizedDescription }
    }
  }
}
