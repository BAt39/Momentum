import AVKit
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MusicTrack: Codable, Identifiable {
  let id: String
  let name: String
  let path: String?
  let link: String?
  let kind: String
  let created: String
  let sourceKey: String?
}
struct FootageImportResult: Decodable {
  let name: String
  let clips: Int
  let added: Int
  let duplicate: Bool
}
struct MusicLibrary: View {
  @ObservedObject var store: Store
  let tracks: [MusicTrack]
  let footageCount: Int
  var showSources = false
  @State var showImport = false
  @State var showLink = false
  @State var showRender = false
  @State var showFootage = false
  @State var selected: MusicTrack?
  @State var player: AVPlayer?
  @State var playingID: String?
  @State private var playbackID: String?
  @State var importing = false
  @State var footageCategory = "auto"
  @State var importNotice: String?
  @State private var removing: MusicTrack?
  @State private var removingID: String?
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Button {
          showImport = true
        } label: {
          Label(L("Импорт аудио"), systemImage: "plus")
        }.buttonStyle(MomentumPrimaryStyle())
        Button {
          showLink = true
        } label: {
          Label(L("Ссылка"), systemImage: "link")
        }.buttonStyle(MomentumGlassStyle())
        Spacer()
      }
      Text(
        L(
          "Отправь аудио в Telegram или импортируй файл здесь. Оно сразу станет доступно для эдитов. Spotify-ссылки сохраняются как закладки."
        )
      ).font(.caption).foregroundStyle(.secondary)
      if tracks.isEmpty {
        EmptyWorkspace(
          title: L("Нет музыки"), symbol: "music.note.list",
          detail: L("Импортируй свой аудиофайл или сохрани ссылку.")
        ).frame(minHeight: 250)
      }
      ForEach(tracks) { t in
        HStack(spacing: 13) {
          Image(systemName: t.kind == "local" ? "waveform" : "link").font(.title2).foregroundStyle(
            .secondary
          ).frame(width: 30)
          VStack(alignment: .leading, spacing: 4) {
            Text(t.name).font(.headline).lineLimit(1)
            Text(
              t.kind == "local"
                ? (t.sourceKey?.hasPrefix("tg-music:") == true
                  ? L("Локальный трек · Telegram") : L("Локальный аудиофайл"))
                : L("Spotify · закладка")
            ).font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          if let path = t.path {
            Button {
              play(t, path)
            } label: {
              Image(systemName: playingID == t.id ? "pause.fill" : "play.fill")
            }.buttonStyle(MomentumGlassStyle()).buttonBorderShape(.circle)
            Button(L("Использовать в эдите")) {
              selected = t
              showRender = true
            }.buttonStyle(MomentumGlassStyle())
          } else if let link = t.link, let url = URL(string: link) {
            Link(L("Открыть"), destination: url)
          }
          Menu {
            Button(role: .destructive) {
              removing = t
            } label: {
              Label(momentumIsEnglish() ? "Remove track" : "Удалить трек", systemImage: "trash")
            }
          } label: {
            Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 24, height: 28)
          }
          .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(
            removingID != nil
          )
          .help(momentumIsEnglish() ? "Track options" : "Действия с треком")
        }.padding(.vertical, 7)
        Line()
      }
      if showSources {
        VStack(alignment: .leading, spacing: 10) {
          HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
              Text(L("Исходники для эдитов")).font(.headline)
              Text(LT("{0} активных планов · автоматическая нарезка роликов", ["\(footageCount)"]))
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            MomentumDropdown(
              title: L("Категория"), selection: $footageCategory,
              items: [
                ("auto", L("Авто")), ("car", L("Машины")), ("roller", L("Роллеры")),
                ("fashion", "Fashion"), ("nightlife", L("Ночная жизнь")), ("city", L("Город")),
                ("detail", L("Детали")), ("estate", L("Люкс / интерьер")), ("yacht", L("Яхты")),
                ("aircraft", L("Авиация")),
              ], compact: true
            ).frame(width: 150).disabled(importing)
            Button {
              showFootage = true
            } label: {
              if importing {
                ProgressView().controlSize(.small)
                Text(L("Нарезка…"))
              } else {
                Label(L("Импорт роликов"), systemImage: "film.stack")
              }
            }.buttonStyle(MomentumGlassStyle()).disabled(importing)
          }
          Text(
            L(
              "Видео до 3 минут / 80 МБ. Momentum отделит сцены, подгонит 16:9 и сохранит исходный ролик. Музыка из видео не используется."
            )
          ).font(.caption).foregroundStyle(.secondary)
          if let importNotice {
            Label(importNotice, systemImage: "checkmark.circle").font(.caption).foregroundStyle(
              .secondary)
          }
        }
      }
    }.momentumSheet(isPresented: $showLink) { MusicLinkEditor(store: store) }
      .momentumSheet(isPresented: $showRender) {
        if let selected {
          RenderMusicEditor(store: store, track: selected, footageCount: footageCount)
        }
      }
      .fileImporter(isPresented: $showImport, allowedContentTypes: [.audio]) { r in
        if case .success(let u) = r {
          Task {
            do {
              let f = try filePayload(u)
              _ = await store.mutate("music", "POST", f)
            } catch { store.error = error.localizedDescription }
          }
        }
      }
      .fileImporter(
        isPresented: $showFootage, allowedContentTypes: [.movie], allowsMultipleSelection: true
      ) { r in
        if case .success(let files) = r {
          importing = true
          importNotice = nil
          let category = footageCategory
          Task {
            defer { importing = false }
            var total = 0
            var duplicates = 0
            for u in files {
              do {
                var f = try filePayload(u)
                f["category"] = category
                let result = try store.decoder.decode(
                  FootageImportResult.self,
                  from: try await store.request("music/footage", method: "POST", data: f))
                total += result.added
                duplicates += result.duplicate ? 1 : 0
                await store.refresh()
                importNotice =
                  LT("Добавлено планов: {0}", ["\(total)"])
                  + (duplicates > 0 ? LT(" · уже в библиотеке: {0}", ["\(duplicates)"]) : "")
              } catch {
                store.error = error.localizedDescription
                break
              }
            }
          }
        }
      }
      .momentumConfirmation(
        momentumIsEnglish() ? "Remove track from library?" : "Удалить трек из библиотеки?",
        isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
        message: (removing?.name ?? "") + "\n"
          + (momentumIsEnglish()
            ? "It will no longer be chosen for new edits. Existing videos are kept."
            : "Он больше не будет использоваться в новых эдитах. Готовые видео останутся."),
        confirm: momentumIsEnglish() ? "Remove" : "Удалить"
      ) {
        if let t = removing {
          removing = nil
          remove(t)
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) {
        notice in
        guard let item = notice.object as? AVPlayerItem, item === player?.currentItem else {
          return
        }
        playingID = nil
        player?.seek(to: .zero)
      }
      .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime)) {
        notice in
        guard let item = notice.object as? AVPlayerItem, item === player?.currentItem else {
          return
        }
        stopPlayback()
        store.error = L("Не удалось открыть аудиофайл")
      }
      .onChange(of: tracks.map(\.id)) { _, ids in
        if let id = playbackID, !ids.contains(id) { stopPlayback() }
      }
      .onDisappear { stopPlayback() }
  }
  private func remove(_ t: MusicTrack) {
    guard removingID == nil else { return }
    removingID = t.id
    if playbackID == t.id { stopPlayback() }
    Task {
      defer { removingID = nil }
      _ = await store.mutate("music/" + t.id, "DELETE")
    }
  }
  private func stopPlayback() {
    player?.pause()
    player = nil
    playbackID = nil
    playingID = nil
  }
  func play(_ t: MusicTrack, _ path: String) {
    if playbackID == t.id, let player {
      if playingID == t.id {
        player.pause()
        playingID = nil
      } else {
        playingID = t.id
        player.play()
      }
      return
    }
    stopPlayback()
    let p = AVPlayer(url: pathURL("music/" + path))
    player = p
    playbackID = t.id
    playingID = t.id
    p.play()
  }
}
struct MusicLinkEditor: View {
  @ObservedObject var store: Store
  @Environment(\.dismiss) var dismiss
  @State var name = ""
  @State var url = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      MomentumModalHeader(
        title: L("Сохранить Spotify-ссылку"),
        subtitle: L("Закладка открывается в Spotify. Для монтажа добавь собственный аудиофайл."),
        close: { dismiss() })
      TextField(L("Название"), text: $name).textFieldStyle(.roundedBorder)
      TextField("https://open.spotify.com/track/…", text: $url).textFieldStyle(.roundedBorder)
      HStack {
        Spacer()
        Button(L("Отмена")) { dismiss() }.buttonStyle(MomentumGlassStyle())
        Button(L("Сохранить")) {
          Task {
            if await store.mutate("music/link", "POST", ["link": url, "name": name]) { dismiss() }
          }
        }.buttonStyle(MomentumPrimaryStyle()).disabled(url.isEmpty)
      }
    }.padding(28).frame(width: 480)
  }
}
struct RenderMusicEditor: View {
  @ObservedObject var store: Store
  let track: MusicTrack
  let footageCount: Int
  @Environment(\.dismiss) var dismiss
  @State var template = "home"
  @State var start = "0"
  @State var bpm = "72.5"
  @State var quote = ""
  @State var recap = false
  @State var busy = false
  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      MomentumModalHeader(
        title: L("Новый эдит"), subtitle: track.name, close: { dismiss() }, disabled: busy)
      MomentumDropdown(
        title: L("Шаблон"), selection: $template,
        items: [("home", "Call This Home · 16:9"), ("win", L("Play To Win · ч/б"))],
        showsLabel: true
      ).onChange(of: template) { _, t in bpm = t == "home" ? "72.5" : "133.94" }
      HStack {
        Text(L("Начало, сек."))
        TextField("0", text: $start).textFieldStyle(.roundedBorder).frame(width: 90)
        Text("BPM")
        TextField("72.5", text: $bpm).textFieldStyle(.roundedBorder).frame(width: 90)
      }
      TextField(L("Цитата (необязательно)"), text: $quote).textFieldStyle(.roundedBorder)
      Toggle(L("Эдит для итогов"), isOn: $recap)
      Text(
        LT(
          "Доступно исходников: {0}. Для шаблона требуется минимум {1} разных клипов достаточной длины. Монтаж локальный, без скачивания музыки.",
          ["\(footageCount)", "\(template=="home" ? 16:24)"])
      ).font(.caption).foregroundStyle(.secondary)
      HStack {
        Spacer()
        Button(L("Отмена")) { dismiss() }.buttonStyle(MomentumGlassStyle()).disabled(busy)
        Button {
          busy = true
          Task {
            defer { busy = false }
            if await store.mutate(
              "music/render", "POST",
              [
                "track_id": track.id, "template": template, "start": start, "bpm": bpm,
                "quote": quote, "recap": recap,
              ])
            {
              dismiss()
            }
          }
        } label: {
          if busy {
            ProgressView().controlSize(.small)
            Text(L("Рендер…"))
          } else {
            Text(L("Создать"))
          }
        }.buttonStyle(MomentumPrimaryStyle()).disabled(
          busy || footageCount < (template == "home" ? 16 : 24) || Double(start) == nil
            || Double(bpm) == nil)
      }
    }.padding(28).frame(width: 490).onAppear {
      let n = track.name.lowercased()
      if n.contains("poison") {
        template = "win"
        start = "10.921"
        bpm = "133.94"
      } else if n.contains("eyes on fire") {
        template = "home"
        start = "127.524"
        bpm = "72.50"
      }
    }
  }
}
