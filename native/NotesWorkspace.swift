import AppKit
import SwiftUI

struct NoteFolder: Codable, Identifiable {
  let id: String
  let name: String
  let created: String
}
struct NoteItem: Codable, Identifiable {
  let id: String
  let entryId: String
  let title: String
  let done: Int
  let created: String
}
struct NoteDraft: Codable {
  let title: String
  let body: String
  let revision: String?
  static func key(_ id: String) -> String { "momentum.note.draft." + id }
  static func read(_ id: String) -> NoteDraft? {
    UserDefaults.standard.data(forKey: key(id)).flatMap {
      try? JSONDecoder().decode(NoteDraft.self, from: $0)
    }
  }
  static func write(_ value: NoteDraft, id: String) {
    if let d = try? JSONEncoder().encode(value) { UserDefaults.standard.set(d, forKey: key(id)) }
  }
  static func clear(_ id: String) { UserDefaults.standard.removeObject(forKey: key(id)) }
}
struct NotesWorkspace: View {
  @ObservedObject var store: Store
  let s: Snapshot
  var openEntry: (Entry) -> Void
  @StateObject private var tools = NoteEditorTools()
  @State var folder = "all"
  @State var selected: String?
  @State var query = ""
  @State var showFolder = false
  @State var title = ""
  @State var content = ""
  @State var loadedID: String?
  @State var loadedRevision: String?
  @State private var savedTitle = ""
  @State private var savedBody = ""
  @State var saving = false
  @State var conflict = false
  @State private var saveError: String?
  @State var saveTask: Task<Void, Never>?
  @State private var showGoal = false
  @State private var creatingGoal = false
  @State private var showLink = false
  @State private var nextSelection: String?
  @State private var selectionToken = UUID()
  @State private var copyingConflict = false
  @State private var creatingNote = false
  @State private var itemDrafts: [String: String] = [:]
  @State private var addingItems = Set<String>()
  @State private var showShopping = false
  @State private var deleteTarget: Entry?
  @State private var deletingID: String?
  @State private var trashedNote: Entry?
  @State private var hiddenDeleted = Set<String>()
  private func tr(_ ru: String, _ en: String) -> String { momentumIsEnglish() ? en : ru }
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  init(store: Store, s: Snapshot, openEntry: @escaping (Entry) -> Void) {
    self.store = store
    self.s = s
    self.openEntry = openEntry
  }
  var notes: [Entry] {
    (store.snapshot?.entries ?? s.entries).filter { e in
      !hiddenDeleted.contains(e.id) && e.kind == "note"
        && (folder == "all" || (folder == "none" ? e.noteFolder == nil : e.noteFolder == folder))
        && (query.isEmpty || ("\(e.title) \(e.body)").localizedCaseInsensitiveContains(query))
    }
    .sorted { a, b in
      if (a.pinned ?? 0) != (b.pinned ?? 0) { return (a.pinned ?? 0) > (b.pinned ?? 0) }
      return a.created > b.created
    }
  }
  var selectedEntry: Entry? {
    (store.snapshot?.entries ?? s.entries).first {
      $0.id == selected && !hiddenDeleted.contains($0.id)
    }
  }
  var currentItems: [NoteItem] {
    (store.snapshot?.noteItems ?? s.noteItems ?? []).filter { $0.entryId == selected }
  }
  var dirty: Bool { loadedID != nil && (savedTitle != title || savedBody != content) }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ViewThatFits(in: .horizontal) {
        HStack {
          Heading(title: L("Заметки"))
          Spacer()
          actions
        }
        VStack(alignment: .leading, spacing: 11) {
          Heading(title: L("Заметки"))
          HStack {
            actions
            Spacer()
          }
        }
      }.padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 16)
      Line()
      if showGoal {
        SavingsGoalWorkspace(
          onCreateNote: { heading, body in createGoalNote(heading, body) }, creating: creatingGoal)
      } else {
        GeometryReader { geo in
          let listWidth = min(275, max(170, geo.size.width * 0.26))
          HStack(spacing: 0) {
            noteList.frame(width: listWidth).clipped()
            Rectangle().fill(hairline).frame(width: 1)
            if let e = selectedEntry {
              ScrollView {
                noteEditor(e, editorHeight: max(220, geo.size.height - 230)).frame(
                  maxWidth: .infinity, alignment: .topLeading)
              }
              .frame(
                width: max(0, geo.size.width - listWidth - 1), height: geo.size.height,
                alignment: .topLeading
              )
              .momentumScrollEdge().modifier(NoteSwitchReveal(noteID: e.id))
            } else {
              EmptyWorkspace(
                title: L("Выбери заметку"), symbol: "note.text",
                detail: L("Создавай обычные записи, списки покупок и мысли.")
              ).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
          }.frame(width: geo.size.width, height: geo.size.height, alignment: .leading).clipped()
        }

      }
    }
    .overlay(alignment: .bottomTrailing) {
      if let deleted = trashedNote {
        HStack(spacing: 12) {
          Image(systemName: "trash").foregroundStyle(.secondary)
          Text(tr("Заметка в корзине", "Note moved to trash")).font(.caption)
          Button(tr("Отменить", "Undo")) { restore(deleted) }.buttonStyle(MomentumGlassStyle())
          Button {
            trashedNote = nil
          } label: {
            Image(systemName: "xmark").font(.caption)
          }.buttonStyle(.plain)
        }
        .padding(12).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12)).padding(
          18
        ).transition(.opacity.combined(with: .offset(y: 8)))
      }
    }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: trashedNote?.id)
    .momentumSheet(isPresented: $showFolder) { FolderEditor(store: store) }
    .momentumConfirmation(
      tr("Удалить заметку?", "Delete note?"),
      isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
      message: tr(
        "Заметка будет перемещена в корзину. Действие можно отменить.",
        "The note will move to trash. You can undo this."), confirm: L("Удалить")
    ) {
      if let target = deleteTarget { deleteNote(target) }
      deleteTarget = nil
    }
    .disabled(copyingConflict)
    .onAppear { if selected == nil, let first = notes.first { load(first) } }
    .onChange(of: folder) { _, _ in reconcileSelection() }
    .onChange(of: selectedEntry?.noteFolder) { _, _ in
      if let e = selectedEntry, folder != "all",
        folder == "none" ? e.noteFolder != nil : e.noteFolder != folder
      {
        reconcileSelection()
      }
    }
    .onChange(of: title) { _, _ in changed() }
    .onChange(of: content) { _, _ in changed() }
    .onChange(of: selectedEntry?.updatedAt) { _, rev in
      guard let e = selectedEntry, loadedID == e.id, rev != loadedRevision, !saving else { return }
      if dirty {
        conflict = true
        recordDraft()
      } else if e.title == savedTitle && e.body == savedBody {
        loadedRevision = rev
      } else {
        load(e)
      }
    }
    .onChange(of: store.online) { _, online in if online && dirty && !conflict { scheduleSave() } }
    .onDisappear {
      recordDraft()
      if !saving { saveTask?.cancel() }
      if dirty && !conflict { Task { await flush() } }
    }
  }
  private var actions: some View {
    HStack(spacing: 8) {
      Button {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.20)) { showGoal.toggle() }
        if dirty && !conflict { Task { await flush() } }
      } label: {
        Label(
          showGoal ? L("К заметкам") : L("Накопления"),
          systemImage: showGoal ? "chevron.left" : "target")
      }.buttonStyle(MomentumGlassStyle())
      if !showGoal {
        Button {
          showFolder = true
        } label: {
          Image(systemName: "folder.badge.plus")
        }.buttonStyle(MomentumGlassStyle()).help(L("Новая папка"))
        Button {
          newNote()
        } label: {
          Label(L("Новая заметка"), systemImage: "square.and.pencil")
        }.buttonStyle(MomentumPrimaryStyle()).disabled(creatingNote)
      }
    }
  }
  private var noteList: some View {
    VStack(alignment: .leading, spacing: 10) {
      MomentumDropdown(
        title: L("Папка"), selection: $folder,
        items: [("all", L("Все заметки")), ("none", L("Без папки"))]
          + (s.noteFolders ?? []).map { ($0.id, $0.name) }, compact: true)
      WorkspaceSearchField(prompt: L("Поиск заметок"), text: $query)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 5) {
          ForEach(notes) { e in
            Button {
              select(e)
            } label: {
              VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                  if (e.pinned ?? 0) > 0 {
                    Image(systemName: "pin.fill").font(.caption2).foregroundStyle(accent)
                  }
                  Text(e.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                  Spacer()
                }
                Text(e.body.isEmpty ? L("Пустая заметка") : e.body).font(.caption).foregroundStyle(
                  .secondary
                ).lineLimit(2)
                HStack {
                  Text(ruDate(parseDay(String((e.updatedAt ?? e.created).prefix(10))), "d MMM"))
                    .font(.caption2).foregroundStyle(.tertiary)
                  Spacer()
                  if nextSelection == e.id && selected != e.id { ProgressView().controlSize(.mini) }
                }
              }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(
                selected == e.id ? uiTone.opacity(0.065) : .clear,
                in: RoundedRectangle(cornerRadius: 8)
              ).overlay(alignment: .leading) {
                Capsule().fill(selected == e.id ? accent : .clear).frame(width: 2).padding(
                  .vertical, 9)
              }.animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: selected == e.id)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
              .contextMenu {
                Button(role: .destructive) {
                  deleteTarget = e
                } label: {
                  Label(tr("Удалить заметку", "Delete note"), systemImage: "trash")
                }.disabled(deletingID != nil)
              }
          }
        }
      }.momentumScrollEdge()
    }.padding(14).background(ink)
  }
  private func noteEditor(_ e: Entry, editorHeight: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        TextField(L("Название"), text: $title).textFieldStyle(.plain).font(
          .system(size: 28, weight: .semibold)
        ).tracking(-0.6)
        Spacer()
        Button {
          Task {
            await flush()
            if !conflict {
              _ = await store.mutate("entries/" + e.id, "PATCH", ["pinned": !((e.pinned ?? 0) > 0)])
            }
          }
        } label: {
          Image(systemName: (e.pinned ?? 0) > 0 ? "pin.fill" : "pin")
        }.buttonStyle(MomentumGlassStyle()).help(L("Закрепить заметку"))
        Button {
          Task {
            await flush()
            if !conflict { openEntry(selectedEntry ?? e) }
          }
        } label: {
          Image(systemName: "paperclip")
        }.buttonStyle(MomentumGlassStyle()).help(L("Вложения и подробности"))
        Button(role: .destructive) {
          deleteTarget = e
        } label: {
          Image(systemName: "trash").font(.system(size: 14, weight: .medium))
        }.buttonStyle(MomentumGlassStyle()).help(tr("Удалить заметку", "Delete note"))
          .accessibilityLabel(tr("Удалить заметку", "Delete note")).disabled(deletingID != nil)
      }
      HStack(spacing: 8) {
        MomentumDropdown(
          title: L("Папка"),
          selection: Binding(
            get: { e.noteFolder ?? "" },
            set: { v in
              Task {
                await flush()
                if !conflict {
                  _ = await store.mutate(
                    "entries/" + e.id, "PATCH", ["note_folder": v.isEmpty ? NSNull() : v as Any])
                }
              }
            }), items: [("", L("Без папки"))] + (s.noteFolders ?? []).map { ($0.id, $0.name) },
          compact: true
        ).frame(maxWidth: 190)
        Spacer()
        // Normal autosave is silent. Only a genuine error remains visible.
        if let saveError {
          Button {
            Task { await flush() }
          } label: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).frame(
              width: 30, height: 30
            ).contentShape(Rectangle())
          }.buttonStyle(.plain).help(saveError)
        }

      }
      if conflict {
        VStack(alignment: .leading, spacing: 7) {
          Label(
            L("Заметка изменилась в Telegram. Твой черновик сохранён."),
            systemImage: "exclamationmark.triangle"
          ).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
          HStack {
            Button(L("Сохранить черновик как копию")) { copyConflict() }.buttonStyle(
              MomentumGlassStyle())
            Button(L("Загрузить новую версию")) {
              if let id = loadedID { NoteDraft.clear(id) }
              load(e)
            }.buttonStyle(MomentumGlassStyle())
          }
        }
      }
      NotesFormattingBar(tools: tools, chooseLink: { showLink.toggle() }).momentumPopover(
        isPresented: $showLink, arrowEdge: .bottom
      ) {
        NoteLinkPicker(
          entries: s.entries.filter { $0.id != e.id },
          choose: { t, target in
            showLink = false
            tools.insertLink(t, target: target)
          })
      }
      Line()
      MathNoteEditor(text: $content, tools: tools, onLink: { target in followLink(target) }).frame(
        height: editorHeight
      ).padding(.vertical, 2).id(e.id)
      HStack(spacing: 4) {
        Image(systemName: "function").font(.caption2)
        Text("2 + 2 =")
        Text(L("Enter или пробел — принять результат")).foregroundStyle(.tertiary)
        Spacer()
      }.font(.caption2).foregroundStyle(.secondary)
      Line()
      DisclosureGroup(isExpanded: $showShopping) {
        VStack(alignment: .leading, spacing: 9) {
          ForEach(currentItems) { i in
            Button {
              Task { _ = await store.mutate("note-items/" + i.id, "PATCH", ["done": i.done == 0]) }
            } label: {
              HStack {
                Image(systemName: i.done == 0 ? "square" : "checkmark.square.fill").foregroundStyle(
                  i.done == 0 ? muted : accent)
                Text(i.title).strikethrough(i.done != 0).foregroundStyle(
                  i.done == 0 ? .primary : .secondary)
                Spacer()
              }.contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
          HStack {
            TextField(
              L("Добавить пункт списка…"),
              text: Binding(get: { itemDrafts[e.id] ?? "" }, set: { itemDrafts[e.id] = $0 })
            ).textFieldStyle(.roundedBorder).onSubmit { addItem(e.id) }
            Button {
              addItem(e.id)
            } label: {
              if addingItems.contains(e.id) {
                ProgressView().controlSize(.mini)
              } else {
                Image(systemName: "plus")
              }
            }.buttonStyle(MomentumGlassStyle()).disabled(
              addingItems.contains(e.id)
                || (itemDrafts[e.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }.padding(.top, 7)
      } label: {
        Label(L("Список покупок"), systemImage: "checklist").font(.subheadline.weight(.medium))
      }
    }.padding(25).background(ink.opacity(0.82)).disabled(deletingID == e.id)
  }
  private func followLink(_ target: String) {
    if target == "goal" {
      showGoal = true
      Task { await flush() }
      return
    }
    guard target.hasPrefix("entry/"),
      let found = (store.snapshot?.entries ?? s.entries).first(where: {
        $0.id == String(target.dropFirst(6))
      })
    else {
      store.error = L("Связанная запись не найдена")
      return
    }
    if found.kind == "note" {
      query = ""
      folder = "all"
      changeSelection(found)
    } else {
      Task {
        await flush()
        if !saving && !conflict { openEntry(found) }
      }
    }
  }
  func load(_ e: Entry) {
    selectionToken = UUID()
    nextSelection = nil
    if !saving { saveTask?.cancel() }
    selected = e.id
    loadedID = e.id
    loadedRevision = e.updatedAt
    conflict = false
    saveError = nil
    showShopping =
      (store.snapshot?.noteItems ?? s.noteItems ?? []).contains { $0.entryId == e.id }
      || !(itemDrafts[e.id] ?? "").isEmpty
    savedTitle = e.title
    savedBody = e.body
    title = e.title
    content = e.body
    if let draft = NoteDraft.read(e.id) {
      if draft.title == e.title && draft.body == e.body {
        NoteDraft.clear(e.id)
      } else {
        title = draft.title
        content = draft.body
        conflict = draft.revision != e.updatedAt
        if conflict { loadedRevision = draft.revision } else { scheduleSave() }
      }
    }
  }
  func select(_ e: Entry) { changeSelection(e) }
  private func reconcileSelection() {
    guard !notes.contains(where: { $0.id == selected }) else { return }
    if let target = nextSelection, notes.contains(where: { $0.id == target }) { return }
    changeSelection(notes.first)
  }
  private func changeSelection(_ e: Entry?) {
    guard !copyingConflict else { return }
    let token = UUID()
    selectionToken = token
    nextSelection = e?.id
    if selected == e?.id {
      nextSelection = nil
      showGoal = false
      return
    }
    func apply() {
      guard selectionToken == token else { return }
      nextSelection = nil
      showGoal = false
      if let e {
        load(store.snapshot?.entries.first { $0.id == e.id } ?? e)
      } else {
        recordDraft()
        saveTask?.cancel()
        selected = nil
        loadedID = nil
        loadedRevision = nil
        conflict = false
        saveError = nil
        savedTitle = ""
        savedBody = ""
        title = ""
        content = ""
        showShopping = false
      }
    }
    if !dirty && !saving {
      apply()
      return
    }
    Task {
      await flush()
      guard selectionToken == token else { return }
      if saving {
        nextSelection = nil
        store.error = tr(
          "Дождись сохранения заметки и повтори.", "Wait for the note to save and try again.")
        return
      }
      recordDraft()
      apply()
    }
  }
  private func recordDraft() {
    guard let id = loadedID, dirty else { return }
    NoteDraft.write(NoteDraft(title: title, body: content, revision: loadedRevision), id: id)
  }
  private func changed() {
    guard deletingID != loadedID || deletingID == nil else { return }
    guard dirty else {
      if let id = loadedID, !saving, !conflict {
        NoteDraft.clear(id)
        saveTask?.cancel()
      }
      return
    }
    recordDraft()
    if !conflict { scheduleSave() }
  }
  private func scheduleSave() {
    guard dirty, !conflict, !saving, deletingID != loadedID else { return }
    saveTask?.cancel()
    saveTask = Task {
      try? await Task.sleep(for: .milliseconds(350))
      if !Task.isCancelled { await persist() }
    }
  }
  private func flush() async {
    recordDraft()
    if !saving { saveTask?.cancel() }
    for _ in 0..<80 {
      if !saving { break }
      try? await Task.sleep(for: .milliseconds(75))
    }
    if dirty && !conflict && !saving { await persist() }
  }
  func persist() async {
    guard dirty, !saving, !conflict, let id = loadedID, deletingID != id else { return }
    let sentTitle = title.isEmpty ? L("Заметка") : title
    let sentBody = content
    let sentDraftTitle = title
    saving = true
    saveError = nil
    let rev: Any = loadedRevision.map { $0 as Any } ?? NSNull()
    let d: [String: Any] = ["title": sentTitle, "body": sentBody, "expected_updated_at": rev]
    do {
      let response = try await store.request("entries/" + id, method: "PATCH", data: d)
      let entry = try store.decoder.decode(Entry.self, from: response)
      if loadedID == id {
        // Only update what was sent. Characters typed during the request
        // remain the unsaved draft and cause a second save.
        loadedRevision = entry.updatedAt
        savedTitle = entry.title
        savedBody = entry.body
        if title == sentDraftTitle { title = entry.title }
        if content == sentBody { content = entry.body }
        if dirty { recordDraft() } else { NoteDraft.clear(id) }
      }
      await store.refresh()
    } catch {
      if loadedID == id {
        let message = error.localizedDescription
        if message.contains("изменилась") || message.contains("changed") {
          conflict = true
        } else {
          saveError = message
        }
        recordDraft()
      }
    }
    saving = false
    if loadedID == id, dirty, !conflict, saveError == nil { scheduleSave() }
  }
  private func deleteNote(_ e: Entry) {
    guard deletingID == nil else { return }
    deletingID = e.id
    if loadedID == e.id {
      recordDraft()
      if !saving { saveTask?.cancel() }
    }
    Task {
      defer { deletingID = nil }
      // Wait for any in-flight autosave so it cannot race the trash mutation.
      for _ in 0..<120 {
        if loadedID != e.id || !saving { break }
        try? await Task.sleep(for: .milliseconds(75))
      }
      if loadedID == e.id && saving {
        store.error = tr(
          "Дождись сохранения заметки и повтори.", "Wait for the note to save and try again.")
        return
      }
      do {
        _ = try await store.request("entries/" + e.id, method: "DELETE", data: [:])
        hiddenDeleted.insert(e.id)
        trashedNote = e
        if loadedID == e.id {
          saveTask?.cancel()
          selected = nil
          loadedID = nil
          loadedRevision = nil
          nextSelection = nil
          conflict = false
          saveError = nil
          savedTitle = ""
          savedBody = ""
          title = ""
          content = ""
        }
        // Keep a pending draft in case Undo is used. It is not uploaded after deletion.
        await store.refresh()
        if selected == nil, let first = notes.first { load(first) }
      } catch {
        store.error = error.localizedDescription
        if loadedID == e.id && dirty && !conflict {
          deletingID = nil
          scheduleSave()
        }
      }
    }
  }
  private func restore(_ e: Entry) {
    Task {
      do {
        _ = try await store.request("entries/" + e.id + "/restore", method: "POST", data: [:])
        hiddenDeleted.remove(e.id)
        trashedNote = nil
        await store.refresh()
        folder = "all"
        query = ""
        if let restored = store.snapshot?.entries.first(where: { $0.id == e.id }) {
          select(restored)
        }
      } catch { store.error = error.localizedDescription }
    }
  }
  private func createGoalNote(_ heading: String, _ body: String) {
    guard !creatingGoal else { return }
    creatingGoal = true
    Task {
      defer { creatingGoal = false }
      await flush()
      do {
        let response = try await store.request(
          "entries", method: "POST",
          data: ["kind": "note", "title": heading, "body": body, "note_folder": NSNull()])
        let e = try store.decoder.decode(Entry.self, from: response)
        await store.refresh()
        folder = "all"
        showGoal = false
        load(e)
      } catch { store.error = error.localizedDescription }
    }
  }
  private func copyConflict() {
    guard !copyingConflict, let old = loadedID else { return }
    recordDraft()
    let originalTitle = title
    let body = content
    let heading = title + L(" (черновик)")
    copyingConflict = true
    Task {
      defer { copyingConflict = false }
      do {
        let response = try await store.request(
          "entries", method: "POST", data: ["kind": "note", "title": heading, "body": body])
        let e = try store.decoder.decode(Entry.self, from: response)
        // A successful POST clears only the exact copied draft, never text typed later.
        if loadedID == old && title == originalTitle && content == body {
          NoteDraft.clear(old)
          savedTitle = title
          savedBody = content
          conflict = false
          await store.refresh()
          folder = "all"
          query = ""
          load(e)
        } else {
          recordDraft()
          await store.refresh()
        }
      } catch { store.error = error.localizedDescription }
    }
  }
  func newNote() {
    guard !creatingNote else { return }
    creatingNote = true
    let targetFolder = folder
    Task {
      defer { creatingNote = false }
      await flush()
      guard !saving else {
        store.error = tr(
          "Дождись сохранения заметки и повтори.", "Wait for the note to save and try again.")
        return
      }
      recordDraft()
      do {
        let d = try await store.request(
          "entries", method: "POST",
          data: [
            "kind": "note", "title": L("Новая заметка"), "body": "",
            "note_folder": targetFolder == "all" || targetFolder == "none"
              ? NSNull() : targetFolder as Any,
          ])
        let e = try store.decoder.decode(Entry.self, from: d)
        await store.refresh()
        recordDraft()
        folder = targetFolder
        query = ""
        showGoal = false
        changeSelection(e)
      } catch { store.error = error.localizedDescription }
    }
  }
  func addItem(_ id: String) {
    guard !addingItems.contains(id) else { return }
    let draft = itemDrafts[id] ?? ""
    let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return }
    addingItems.insert(id)
    Task {
      defer { addingItems.remove(id) }
      if await store.mutate("notes/" + id + "/items", "POST", ["title": t]), itemDrafts[id] == draft
      {
        itemDrafts[id] = ""
      }
    }
  }
}
struct FolderEditor: View {
  @ObservedObject var store: Store
  @Environment(\.dismiss) var dismiss
  @State var name = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      MomentumModalHeader(title: L("Новая папка заметок"), close: { dismiss() })
      TextField(L("Название"), text: $name).textFieldStyle(.roundedBorder)
      HStack {
        Spacer()
        Button(L("Отмена")) { dismiss() }.buttonStyle(MomentumGlassStyle())
        Button(L("Создать")) {
          Task { if await store.mutate("notes/folders", "POST", ["name": name]) { dismiss() } }
        }.buttonStyle(MomentumPrimaryStyle()).disabled(name.isEmpty)
      }
    }.padding(28).frame(width: 445)
  }
}

// Retain editor identity between save refreshes. Only an intentional note switch
// fades the new editor in; never animate line layout, scroll or text entry.
private struct NoteSwitchReveal: ViewModifier {
  let noteID: String
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var amount = 1.0
  func body(content: Content) -> some View {
    content.opacity(amount)
      .task(id: noteID) {
        guard !reduceMotion else {
          amount = 1
          return
        }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { amount = 0.45 }
        do {
          try await Task.sleep(for: .milliseconds(25))
          withAnimation(.easeOut(duration: 0.20)) { amount = 1 }
        } catch {}
      }
  }
}
