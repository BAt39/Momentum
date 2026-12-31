import AVKit
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct EntryEditor: View {
  @ObservedObject var store: Store
  let request: EntryRequest
  var onClose: (() -> Void)?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @StateObject private var audio = RecordAudioPlayer()
  @State private var activeID: String?
  @State private var editing: Bool
  @State private var title: String
  @State private var bodyText: String
  @State private var kind: String
  @State private var projectID: String
  @State private var versionID: String
  @State private var priority: Int
  @State private var dueEnabled: Bool
  @State private var date: Date
  @State private var repeatEnabled: Bool
  @State private var repeatStart: Date
  @State private var repeatEnd: Date
  @State private var repeatTarget: String
  @State private var baselineRevision: String?
  @State private var attached: [URL] = []
  @State private var picking = false
  @State private var saving = false
  @State private var uploading = false
  @State private var uploadStatus = ""
  @State private var inlineError: String?
  @State private var deleteConfirm = false
  @State private var discardConfirm = false
  @State private var retrying = false
  @State private var revisedText = ""
  @State private var voicePreview = false
  @State private var rerouting = false
  @State private var galleryIndex: Int? = nil
  @State private var movie: RefFile? = nil
  init(store: Store, request: EntryRequest, onClose: (() -> Void)? = nil) {
    self.store = store
    self.request = request
    self.onClose = onClose
    let e = request.entry
    let pid = e?.project ?? request.project ?? ""
    _activeID = State(initialValue: e?.id)
    _editing = State(initialValue: e == nil)
    _title = State(initialValue: e?.title ?? "")
    _bodyText = State(initialValue: e?.body ?? "")
    _kind = State(initialValue: e?.kind ?? request.kind)
    _projectID = State(initialValue: pid)
    _versionID = State(
      initialValue: e != nil
        ? (e?.versionId ?? "") : (request.version ?? store.project(pid)?.activeVersion ?? ""))
    _priority = State(initialValue: e?.priorityRank ?? 3)
    _baselineRevision = State(initialValue: e?.updatedAt)
    let due = e?.due ?? request.due
    _dueEnabled = State(initialValue: due != nil)
    _date = State(initialValue: due.map(parseDay) ?? Date())
    let today = store.snapshot?.today ?? dayString(Date())
    let rule = (store.snapshot?.recurringTasks ?? []).first {
      $0.id == e?.recurrenceId && $0.active
    }
    let canEdit = rule != nil && (e?.recurrenceDay ?? today) >= today
    let start = rule.map { parseDay($0.startDate) } ?? parseDay(max(today, due ?? today))
    _repeatEnabled = State(initialValue: canEdit)
    _repeatStart = State(initialValue: start)
    _repeatEnd = State(
      initialValue: rule.map { parseDay($0.endDate) }
        ?? (Calendar.current.date(byAdding: .day, value: 29, to: start) ?? start))
    _repeatTarget = State(initialValue: canEdit ? rule?.target ?? "" : "")
    if canEdit { _title = State(initialValue: rule?.title ?? e?.title ?? "") }

  }
  private var readOnly: Bool { activeID != nil && !editing }
  private var entryNow: Entry? {
    activeID.flatMap { id in
      store.snapshot?.entries.first { $0.id == id }
        ?? (request.entry?.id == id ? request.entry : nil)
    }
  }
  private var currentRule: RecurringTask? {
    guard let rid = entryNow?.recurrenceId else { return nil }
    return store.snapshot?.recurringTasks?.first { $0.id == rid }
  }
  private var serverToday: String { store.snapshot?.today ?? dayString(Date()) }
  private var linkedDay: String? { entryNow?.recurrenceDay }
  private var editableRule: RecurringTask? {
    guard let rule = currentRule, rule.active, (linkedDay ?? "") >= serverToday else { return nil }
    return rule
  }
  private var mayRepeat: Bool {
    linkedDay == nil
      ? (entryNow?.completed == nil || entryNow?.completed?.prefix(10) == serverToday.prefix(10))
      : editableRule != nil
  }
  private var repeatDays: Int {
    (Calendar.current.dateComponents(
      [.day], from: Calendar.current.startOfDay(for: repeatStart),
      to: Calendar.current.startOfDay(for: repeatEnd)
    ).day ?? -1) + 1
  }
  private var repeatValid: Bool {
    !repeatEnabled
      || (repeatDays >= 1 && repeatDays <= 366 && dayString(repeatEnd) >= serverToday
        && (linkedDay == nil
          ? dayString(repeatStart) >= serverToday
          : dayString(repeatEnd) >= (linkedDay ?? serverToday)))
  }
  private func rep(_ ru: String, _ en: String) -> String { momentumIsEnglish() ? en : ru }
  private var repeatDirty: Bool {
    if let rule = editableRule {
      return !repeatEnabled || repeatTarget != rule.target || dayString(repeatEnd) != rule.endDate
    }
    return repeatEnabled && mayRepeat
  }
  private var refs: [RefFile] { entryNow?.attachments ?? [] }
  private var photos: [RefFile] { refs.filter { $0.isPhoto } }
  private var sounds: [RefFile] { refs.filter { $0.isAudio } }
  private var others: [RefFile] { refs.filter { !$0.isPhoto && !$0.isAudio } }
  private var busy: Bool { saving || uploading || rerouting }
  private var dirty: Bool {
    if !attached.isEmpty { return true }
    guard !readOnly else { return false }
    guard let e = entryNow else { return !title.isEmpty || !bodyText.isEmpty || repeatEnabled }
    let base = editableRule?.title ?? e.title
    return title != base || bodyText != e.body || kind != e.kind || projectID != (e.project ?? "")
      || versionID != (e.versionId ?? "") || repeatDirty
      || (kind == "task"
        && (priority != e.priorityRank
          || (!repeatEnabled && linkedDay == nil && (dueEnabled ? dayString(date) : nil) != e.due)))
  }
  var body: some View {
    GeometryReader { geo in
      ZStack {
        WorkspaceBackdrop().ignoresSafeArea()
        VStack(spacing: 0) {
          header
          Line()
          if geo.size.width >= 920 {
            HStack(alignment: .top, spacing: 0) {
              ScrollView {
                details.id(readOnly).transition(.opacity).animation(
                  reduceMotion ? nil : .easeInOut(duration: 0.20), value: readOnly
                ).padding(30).frame(maxWidth: .infinity, alignment: .leading)
              }.momentumScrollEdge().frame(maxWidth: .infinity, maxHeight: .infinity)
              Rectangle().fill(hairline).frame(width: 1)
              ScrollView { mediaPanel.padding(25).frame(maxWidth: .infinity, alignment: .leading) }
                .momentumScrollEdge().frame(width: min(420, max(285, geo.size.width * 0.30))).frame(
                  maxHeight: .infinity)
            }.frame(maxWidth: 1330, maxHeight: .infinity)
          } else {
            ScrollView {
              VStack(alignment: .leading, spacing: 26) {
                details
                Line()
                mediaPanel
              }.padding(24).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }.momentumScrollEdge()
          }
          Line()
          footer
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        if let i = galleryIndex, !photos.isEmpty {
          RecordGallery(
            photos: photos,
            index: Binding(get: { min(i, photos.count - 1) }, set: { galleryIndex = $0 }),
            close: { galleryIndex = nil }, save: { saveFile($0) })
        }
        if let movie {
          ZStack {
            ink.ignoresSafeArea()
            VStack(spacing: 12) {
              HStack {
                Button {
                  self.movie = nil
                } label: {
                  Label(L("Назад"), systemImage: "chevron.left")
                }.buttonStyle(MomentumGlassStyle()).keyboardShortcut(.cancelAction)
                Text(movie.attachmentName).lineLimit(1)
                Spacer()
                Button {
                  saveFile(movie)
                } label: {
                  Image(systemName: "square.and.arrow.down")
                }.buttonStyle(MomentumGlassStyle())
              }.padding(22)
              RecordMovie(url: movie.mediaURL).padding(.horizontal, 22).padding(.bottom, 22)
            }
          }.id(movie.id)
        }
      }
    }.frame(minWidth: 520, minHeight: 430)
      .fileImporter(
        isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true
      ) { result in
        switch result {
        case .success(let urls):
          if readOnly, let id = activeID {
            attached.append(contentsOf: urls)
            Task { await uploadPending(id) }
          } else {
            attached.append(contentsOf: urls)
          }
        case .failure(let error): inlineError = error.localizedDescription
        }
      }
      .onDisappear { audio.stop() }
      .momentumConfirmation(
        L("Удалить запись?"), isPresented: $deleteConfirm, confirm: L("Удалить")
      ) {
        if let id = activeID {
          Task { if await store.mutate("entries/" + id, "DELETE") { finishClose() } }
        }
      }
      .momentumConfirmation(
        L("Закрыть без сохранения?"), isPresented: $discardConfirm, confirm: L("Не сохранять"),
        cancel: L("Продолжить редактирование")
      ) { finishClose() }
  }
  private var header: some View {
    HStack(spacing: 13) {
      Button {
        requestClose()
      } label: {
        Label(L("Назад"), systemImage: "chevron.left")
      }.buttonStyle(MomentumGlassStyle()).keyboardShortcut(.cancelAction).disabled(busy)
      Rectangle().fill(hairline).frame(width: 1, height: 23)
      Image(systemName: glyph(readOnly ? (entryNow?.kind ?? kind) : kind)).foregroundStyle(accent)
      Text(
        activeID == nil
          ? rep("Новая запись", "New record") : label(readOnly ? (entryNow?.kind ?? kind) : kind)
      ).font(.system(size: 15, weight: .semibold))
      if entryNow?.done == true {
        Label(L("Выполнено"), systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(
          accent)
      }
      Spacer()
      if uploading || saving {
        ProgressView().controlSize(.small).help(
          uploadStatus.isEmpty ? L("Сохраняю…") : uploadStatus)
      }
      if readOnly {
        Button {
          beginEdit()
        } label: {
          Label(L("Редактировать"), systemImage: "pencil")
        }.buttonStyle(MomentumGlassStyle()).disabled(busy)
      }
    }.padding(.horizontal, 25).padding(.vertical, 15)
  }
  private var details: some View {
    VStack(alignment: .leading, spacing: 20) {
      if readOnly {
        Text(entryNow?.title ?? title).font(.system(size: 33, weight: .semibold)).tracking(-0.9)
          .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).frame(
            maxWidth: .infinity, alignment: .leading)
        metadata
        if let rule = currentRule, rule.active {
          HStack(spacing: 10) {
            Image(systemName: "repeat").foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 4) {
              Text(rep("Каждый день", "Every day")).font(.subheadline.weight(.semibold))
              Text(
                (rule.target.isEmpty ? "" : rule.target + " · ") + rep("до ", "until ")
                  + ruDate(parseDay(rule.endDate), "d MMM yyyy")
              ).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
          }.padding(13).background(uiTone.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        }
        if let e = entryNow, e.kind == "task" {
          HStack {
            Text(L("Приоритет")).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Text(priorityName(e.priorityRank)).font(.caption).foregroundStyle(.secondary)
            PriorityMenu(
              value: e.priorityRank, large: true,
              changed: { rank in
                Task { _ = await store.mutate("entries/" + e.id, "PATCH", ["priority": rank]) }
              })
          }.padding(13).background(uiTone.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        }
        Line()
        sectionLabel(L("ПОДРОБНОСТИ"))
        let text = entryNow?.body ?? bodyText
        if text.isEmpty {
          Text(L("Пока без подробностей")).font(.subheadline).foregroundStyle(.secondary)
        } else {
          Text(text).font(.system(size: 16)).lineSpacing(6).textSelection(.enabled).fixedSize(
            horizontal: false, vertical: true
          ).frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        TextField(L("Название записи"), text: $title, axis: .vertical)
          .font(.system(size: 32, weight: .semibold)).tracking(-0.7).textFieldStyle(.plain)
          .lineLimit(1...5).padding(.vertical, 9)
        kindField
        Line()
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .top, spacing: 16) {
            projectField
            versionField
          }
          VStack(alignment: .leading, spacing: 10) {
            projectField
            versionField
          }
        }
        if kind == "task" {
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
              Label(L("Приоритет"), systemImage: "flag").font(.subheadline).foregroundStyle(
                .secondary)
              Spacer()
              PriorityPicker(value: $priority)
            }
            VStack(alignment: .leading, spacing: 8) {
              Label(L("Приоритет"), systemImage: "flag").font(.subheadline).foregroundStyle(
                .secondary)
              PriorityPicker(value: $priority)
            }
          }.padding(.vertical, 7)
          if !repeatEnabled && linkedDay == nil {
            HStack {
              Label(L("Срок выполнения"), systemImage: "calendar").font(.subheadline)
                .foregroundStyle(.secondary)
              Spacer()
              MomentumDateField(
                title: L("Срок выполнения"), selection: $date, unset: !dueEnabled,
                onPick: { dueEnabled = true }, onClear: { dueEnabled = false }
              ).frame(width: 174)
            }.padding(.vertical, 5)
          }
          if mayRepeat {
            repeatCard
          } else if let fixed = linkedDay {
            HStack {
              Label(rep("Отметка за день", "Daily check-in"), systemImage: "repeat")
                .foregroundStyle(.secondary)
              Spacer()
              Text(ruDate(parseDay(fixed), "d MMM yyyy"))
            }.font(.subheadline).padding(13).background(
              uiTone.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
          }

        }
        Line()
        sectionLabel(L("ПОДРОБНОСТИ"))
        ZStack(alignment: .topLeading) {
          if bodyText.isEmpty {
            Text(L("Добавь описание, план или любые детали…")).font(.system(size: 15))
              .foregroundStyle(.tertiary).padding(.top, 13).padding(.leading, 11).allowsHitTesting(
                false)
          }
          MathNoteEditor(text: $bodyText).frame(minHeight: 250).padding(5)
        }.background(uiTone.opacity(0.018), in: RoundedRectangle(cornerRadius: 10))
      }
      if voicePreview {
        VStack(alignment: .leading, spacing: 10) {
          Text(L("Новая расшифровка")).font(.headline)
          Text(L("Исправь слова перед сортировкой. Исходное аудио останется.")).font(.caption)
            .foregroundStyle(.secondary)
          TextEditor(text: $revisedText).font(.body).frame(minHeight: 170).scrollContentBackground(
            .hidden
          ).padding(7).background(uiTone.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
          HStack {
            Button(L("В подробности")) {
              if readOnly { beginEdit() }
              bodyText = revisedText
              voicePreview = false
            }.buttonStyle(MomentumGlassStyle())
            Spacer()
            Button(L("Разложить на записи")) { routeVoice() }.buttonStyle(MomentumPrimaryStyle())
              .disabled(rerouting || revisedText.isEmpty)
          }
        }.padding(14).background(surface, in: RoundedRectangle(cornerRadius: 10))
      }
      if let e = entryNow, !e.original.isEmpty, e.original != e.body {
        DisclosureGroup(L("Исходное сообщение")) {
          Text(e.original).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            .padding(.top, 8)
        }.font(.subheadline)
      }
      if let error = inlineError {
        Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(
          .orange
        ).fixedSize(horizontal: false, vertical: true)
      }
    }
  }
  private var repeatCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        Image(systemName: "repeat").foregroundStyle(repeatEnabled ? accent : .secondary)
        VStack(alignment: .leading, spacing: 3) {
          Text(rep("Повторять каждый день", "Repeat every day")).font(
            .subheadline.weight(.semibold))
          Text(rep("Одна отметка на каждый день", "One check-in each day")).font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Toggle("", isOn: $repeatEnabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
      }
      if repeatEnabled {
        Divider().overlay(hairline)
        VStack(alignment: .leading, spacing: 6) {
          Text(rep("НОРМА НА ДЕНЬ", "DAILY TARGET")).font(.system(size: 10, weight: .semibold))
            .tracking(1).foregroundStyle(.secondary)
          TextField(
            rep("Например, 1 час или 10 раз", "e.g. 1 hour or 10 reps"), text: $repeatTarget
          ).textFieldStyle(.plain).padding(9).background(
            uiTone.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        }
        ViewThatFits(in: .horizontal) {
          HStack {
            repeatStartField
            Spacer()
            repeatEndField
          }
          VStack(alignment: .leading, spacing: 8) {
            repeatStartField
            repeatEndField
          }
        }
        HStack {
          Text(rep("Период", "Period")).foregroundStyle(.secondary)
          Spacer()
          Text("\(max(0,repeatDays)) " + rep("дн.", "days")).monospacedDigit().foregroundStyle(
            repeatValid ? accent : .orange)
        }.font(.caption)
        Text(
          rep(
            "Каждый день появится отдельная отметка. Пропущенные дни сохранятся в истории.",
            "A separate check-in appears each day. Missed days stay in history.")
        ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      } else if editableRule != nil {
        Text(
          rep(
            "После сохранения новые дни не будут создаваться. История сохранится.",
            "After saving, no new days will be created. History is kept.")
        ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }.padding(13).background(uiTone.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
      .overlay(
        RoundedRectangle(cornerRadius: 10).strokeBorder(
          repeatEnabled ? accent.opacity(0.25) : hairline)
      )
      .onChange(of: repeatStart) { _, v in if repeatEnd < v { repeatEnd = v } }
  }
  @ViewBuilder private var repeatStartField: some View {
    if editableRule != nil {
      HStack {
        Text(rep("С", "From")).foregroundStyle(.secondary)
        Text(ruDate(repeatStart, "d MMM yyyy"))
      }.font(.caption)
    } else {
      VStack(alignment: .leading, spacing: 5) {
        Text(rep("С", "From")).font(.caption).foregroundStyle(.secondary)
        MomentumDateField(
          title: rep("Начало", "Start"), selection: $repeatStart, minimum: parseDay(serverToday)
        ).frame(maxWidth: 190)
      }
    }
  }
  private var repeatEndField: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(rep("До", "Until")).font(.caption).foregroundStyle(.secondary)
      MomentumDateField(
        title: rep("До", "Until"), selection: $repeatEnd,
        minimum: max(repeatStart, parseDay(linkedDay ?? serverToday))
      ).frame(maxWidth: 190)
    }
  }
  private var metadata: some View {
    let e = entryNow
    return ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) {
        metadataProject(e)
        metadataDue(e)
        metadataSource(e)
      }
      VStack(alignment: .leading, spacing: 7) {
        metadataProject(e)
        metadataDue(e)
        metadataSource(e)
      }
    }
  }
  @ViewBuilder private func metadataProject(_ e: Entry?) -> some View {
    if let p = store.project(e?.project) {
      chip(p.name, "folder", Color(hex: p.color))
    } else {
      chip(L("Личное"), "person", .secondary)
    }
  }
  @ViewBuilder private func metadataDue(_ e: Entry?) -> some View {
    if let due = e?.due { chip(ruDate(parseDay(due), "d MMMM"), "calendar", .secondary) }
  }
  @ViewBuilder private func metadataSource(_ e: Entry?) -> some View {
    if e?.source == "telegram" { chip("Telegram", "paperplane", .secondary) }
  }
  private func chip(_ title: String, _ symbol: String, _ color: Color) -> some View {
    Label(title, systemImage: symbol).font(.caption).foregroundStyle(color).padding(.horizontal, 10)
      .padding(.vertical, 7).background(uiTone.opacity(0.055), in: Capsule())
  }
  private var kindField: some View {
    MomentumTabs(
      selection: $kind, items: ["task", "idea", "note", "inbox"].map { ($0, label($0)) }
    ).disabled(linkedDay != nil)
  }
  private var projectField: some View {
    editorField(L("ПРОЕКТ")) {
      MomentumDropdown(
        title: L("Проект"),
        selection: Binding(
          get: { projectID },
          set: { v in
            if projectID != v {
              projectID = v
              versionID = store.project(v)?.activeVersion ?? ""
            }
          }), items: [("", L("Личное"))] + (store.snapshot?.projects ?? []).map { ($0.id, $0.name) }
      )
    }
  }
  @ViewBuilder private var versionField: some View {
    if !projectID.isEmpty, let vs = store.snapshot?.versions?.filter({ $0.projectId == projectID }),
      !vs.isEmpty
    {
      editorField(L("ВЕРСИЯ")) {
        MomentumDropdown(
          title: L("Версия"), selection: $versionID,
          items: [("", L("Без версии"))] + vs.map { ($0.id, $0.label) })
      }
    }
  }
  private func editorField<V: View>(_ title: String, @ViewBuilder content: () -> V) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      sectionLabel(title)
      content()
    }.frame(minWidth: 130, maxWidth: .infinity, alignment: .leading)
  }
  private func sectionLabel(_ title: String) -> some View {
    Text(title).font(.system(size: 10, weight: .semibold)).tracking(1.1).foregroundStyle(.secondary)
  }
  private var mediaPanel: some View {
    VStack(alignment: .leading, spacing: 19) {
      HStack {
        VStack(alignment: .leading, spacing: 4) {
          Text(L("Вложения")).font(.system(size: 23, weight: .semibold))
          Text(refs.isEmpty ? L("Фото, голосовые и файлы") : LT("{0} файлов", ["\(refs.count)"]))
            .font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Button {
          picking = true
        } label: {
          Label(L("Добавить"), systemImage: "plus")
        }.buttonStyle(MomentumGlassStyle()).disabled(busy)
      }
      if refs.isEmpty && attached.isEmpty {
        VStack(spacing: 9) {
          Image(systemName: "paperclip").font(.system(size: 23, weight: .light)).foregroundStyle(
            .secondary)
          Text(L("Вложения появятся здесь")).font(.subheadline.weight(.medium))
          Text(L("Можно добавить несколько файлов сразу.")).font(.caption).foregroundStyle(
            .secondary)
        }.frame(maxWidth: .infinity, minHeight: 115).padding(.vertical, 10)
      }
      if !photos.isEmpty {
        sectionLabel(LT("ФОТО · {0}", ["\(photos.count)"]))
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 170, maximum: 270), spacing: 11)],
          alignment: .leading, spacing: 11
        ) {
          ForEach(Array(photos.enumerated()), id: \.element.id) { i, ref in
            RecordPhotoTile(
              ref: ref,
              open: {
                audio.stop()
                galleryIndex = i
              })
          }
        }
      }
      if !sounds.isEmpty {
        sectionLabel(LT("АУДИО · {0}", ["\(sounds.count)"]))
        ForEach(sounds) { ref in
          RecordAudioRow(
            ref: ref, player: audio, retry: retrying ? nil : { retryVoice(ref) },
            onOpen: { openFile(ref) }, onSave: { saveFile(ref) })
        }
        if retrying {
          HStack {
            ProgressView().controlSize(.mini)
            Text(L("Распознаю голос…")).font(.caption).foregroundStyle(.secondary)
          }
        }
      }
      if !others.isEmpty {
        sectionLabel(LT("ФАЙЛЫ · {0}", ["\(others.count)"]))
        ForEach(others) { ref in
          HStack(spacing: 10) {
            Image(systemName: ref.isMovie ? "film" : "doc").font(.title2).foregroundStyle(accent)
              .frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
              Text(ref.attachmentName).font(.subheadline).lineLimit(2)
              if let cap = ref.caption, !cap.isEmpty {
                Text(cap).font(.caption).foregroundStyle(.secondary)
              }
            }
            Spacer()
            Button {
              if ref.isMovie {
                audio.stop()
                movie = ref
              } else {
                openFile(ref)
              }
            } label: {
              Image(systemName: ref.isMovie ? "play.circle" : "arrow.up.right.square")
            }.buttonStyle(MomentumGlassStyle()).help(L("Открыть"))
            Button {
              saveFile(ref)
            } label: {
              Image(systemName: "square.and.arrow.down")
            }.buttonStyle(MomentumGlassStyle()).help(L("Сохранить копию"))
          }.padding(11).background(uiTone.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        }
      }
      if !attached.isEmpty {
        sectionLabel(LT("К ЗАГРУЗКЕ · {0}", ["\(attached.count)"]))
        ForEach(Array(attached.enumerated()), id: \.offset) { i, url in
          HStack {
            Image(systemName: "doc.badge.plus")
            Text(url.lastPathComponent).lineLimit(2)
            Spacer()
            Button {
              attached.remove(at: i)
            } label: {
              Image(systemName: "xmark.circle")
            }.buttonStyle(.plain).disabled(busy)
          }.font(.caption).padding(9).background(
            uiTone.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
        }
        if readOnly, let id = activeID, !uploading {
          Button(L("Загрузить оставшиеся")) { Task { await uploadPending(id) } }.buttonStyle(
            MomentumPrimaryStyle())
        }
      }
    }
  }
  private var footer: some View {
    HStack(spacing: 12) {
      if activeID != nil {
        Button(role: .destructive) {
          deleteConfirm = true
        } label: {
          Image(systemName: "trash")
        }.buttonStyle(MomentumGlassStyle()).help(L("Удалить запись")).disabled(busy)
      }
      if !readOnly && dirty {
        Text(L("Несохранённые изменения")).font(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      if readOnly {
        if let e = entryNow, e.kind == "task" {
          Button {
            store.toggle(e)
          } label: {
            Label(
              e.done ? L("Вернуть в задачи") : L("Выполнить"),
              systemImage: e.done ? "arrow.uturn.backward" : "checkmark")
          }.buttonStyle(MomentumPrimaryStyle()).disabled(busy)
        }
      } else {
        Button(L("Отмена")) {
          if activeID != nil && !dirty { editing = false } else { requestClose() }
        }.buttonStyle(MomentumGlassStyle()).disabled(busy)
        Button(L("Сохранить")) { save() }.buttonStyle(MomentumPrimaryStyle()).keyboardShortcut(
          .defaultAction
        ).disabled(
          title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy
            || (kind == "task" && !repeatValid))
      }
    }.padding(.horizontal, 25).padding(.vertical, 15)
  }
  private func beginEdit() {
    if let e = entryNow {
      title = e.title
      bodyText = e.body
      kind = e.kind
      projectID = e.project ?? ""
      versionID = e.versionId ?? ""
      priority = e.priorityRank
      dueEnabled = e.due != nil
      date = e.due.map(parseDay) ?? Date()
      baselineRevision = e.updatedAt
    }
    if let rule = editableRule {
      repeatEnabled = true
      repeatStart = parseDay(rule.startDate)
      repeatEnd = parseDay(rule.endDate)
      repeatTarget = rule.target
      title = rule.title
    } else {
      repeatEnabled = false
      repeatStart = parseDay(max(serverToday, entryNow?.due ?? serverToday))
      repeatEnd = Calendar.current.date(byAdding: .day, value: 29, to: repeatStart) ?? repeatStart
      repeatTarget = ""
    }
    editing = true
    inlineError = nil
  }
  private func requestClose() {
    if galleryIndex != nil {
      galleryIndex = nil
      return
    }
    if movie != nil {
      movie = nil
      return
    }
    if dirty && (!readOnly || !attached.isEmpty) { discardConfirm = true } else { finishClose() }
  }
  private func finishClose() {
    audio.stop()
    if let onClose { onClose() } else { dismiss() }
  }
  private func save() {
    saving = true
    inlineError = nil
    Task {
      defer {
        saving = false
        uploadStatus = ""
      }
      var data: [String: Any] = [
        "title": title, "kind": kind, "body": bodyText,
        "project": projectID.isEmpty ? NSNull() : projectID as Any,
        "version_id": versionID.isEmpty ? NSNull() : versionID as Any,
        "due": kind == "task" && dueEnabled ? dayString(date) as Any : NSNull(),
      ]
      if kind == "task" {
        data["priority"] = priority
        if let fixed = linkedDay { data["due"] = fixed }
        if repeatEnabled && mayRepeat {
          data["recurrence"] = [
            "enabled": true, "title": title, "target": repeatTarget,
            "start_date": dayString(repeatStart), "end_date": dayString(repeatEnd),
          ]
          if linkedDay == nil { data["due"] = dayString(repeatStart) }
        } else if editableRule != nil {
          data["recurrence"] = ["enabled": false]
        }
      }
      if let id = activeID {
        if let rev = baselineRevision { data["expected_updated_at"] = rev }
        do {
          _ = try await store.request("entries/" + id, method: "PATCH", data: data)
          await store.refresh()
          baselineRevision = entryNow?.updatedAt
        } catch {
          inlineError = error.localizedDescription
          return
        }
      } else {
        do {
          let result = try await store.request("entries", method: "POST", data: data)
          let e = try store.decoder.decode(Entry.self, from: result)
          activeID = e.id
          await store.refresh()
          baselineRevision = entryNow?.updatedAt
        } catch {
          inlineError = error.localizedDescription
          return
        }
      }
      if let id = activeID {
        await uploadPending(id)
        if attached.isEmpty { editing = false }
      }
    }
  }
  private func uploadPending(_ id: String) async {
    guard !uploading else { return }
    uploading = true
    defer {
      uploading = false
      uploadStatus = ""
    }
    inlineError = nil
    let total = attached.count
    var done = 0
    while let url = attached.first {
      uploadStatus = LT("Загрузка {0}/{1}", ["\(done+1)", "\(total)"])
      do {
        let payload = try filePayload(url)
        _ = try await store.request("entries/" + id, method: "PATCH", data: ["file": payload])
        attached.removeFirst()
        done += 1
      } catch {
        inlineError = LT(
          "Не удалось добавить {0}: {1}",
          ["\(url.lastPathComponent)", "\(error.localizedDescription)"])
        break
      }
    }
    await store.refresh()
    baselineRevision = entryNow?.updatedAt
  }
  private func retryVoice(_ f: RefFile) {
    guard let id = activeID else { return }
    retrying = true
    Task {
      defer { retrying = false }
      do {
        let result = try await store.request(
          "entries/" + id + "/transcribe", method: "POST", data: ["attachment": f.attachment])
        let obj = try JSONSerialization.jsonObject(with: result) as? [String: Any]
        revisedText = obj?["text"] as? String ?? ""
        voicePreview = true
      } catch { inlineError = error.localizedDescription }
    }
  }
  private func routeVoice() {
    guard let id = activeID else { return }
    rerouting = true
    Task {
      defer { rerouting = false }
      if await store.mutate("entries/" + id + "/route-transcript", "POST", ["text": revisedText]) {
        finishClose()
      }
    }
  }
  private func openFile(_ ref: RefFile) {
    Task {
      do { try await RecordFileAccess.open(ref) } catch { inlineError = error.localizedDescription }
    }
  }
  private func saveFile(_ ref: RefFile) {
    Task {
      do { try await RecordFileAccess.save(ref) } catch { inlineError = error.localizedDescription }
    }
  }
}
private struct RecordMovie: View {
  let url: URL
  @State private var player: AVPlayer?
  var body: some View {
    ZStack {
      Color.black
      if let player { VideoPlayer(player: player) } else { ProgressView() }
    }.onAppear {
      let p = AVPlayer(url: url)
      player = p
      p.play()
    }.onDisappear {
      player?.pause()
      player = nil
    }
  }
}
