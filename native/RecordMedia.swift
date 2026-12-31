import AVFoundation
import AVKit
import AppKit
import SwiftUI

extension RefFile {
  var fileExtension: String { URL(fileURLWithPath: attachment).pathExtension.lowercased() }
  var isPhoto: Bool {
    attachmentType.hasPrefix("image/")
      || ["jpg", "jpeg", "png", "webp", "heic", "heif", "gif", "tiff", "bmp"].contains(
        fileExtension)
  }
  var isAudio: Bool {
    attachmentType.hasPrefix("audio/")
      || ["ogg", "oga", "opus", "wav", "mp3", "m4a", "aac", "flac", "aiff"].contains(fileExtension)
  }
  var isMovie: Bool {
    attachmentType.hasPrefix("video/") || ["mp4", "mov", "m4v"].contains(fileExtension)
  }
  var mediaURL: URL { pathURL("files/" + attachment) }
}

enum RecordFileAccess {
  static func fetch(_ ref: RefFile, in folder: URL) async throws -> URL {
    guard
      ref.attachment.range(of: "^[a-f0-9]{32}\\.[a-z0-9]{1,8}$", options: .regularExpression) != nil
    else { throw APIError(message: L("Некорректное вложение")) }
    let (file, response) = try await URLSession.shared.download(from: ref.mediaURL)
    guard let h = response as? HTTPURLResponse, (200..<300).contains(h.statusCode) else {
      throw APIError(message: L("Файл недоступен"))
    }
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let target = folder.appendingPathComponent(ref.attachment)
    if FileManager.default.fileExists(atPath: target.path) {
      try FileManager.default.removeItem(at: target)
    }
    try FileManager.default.moveItem(at: file, to: target)
    return target
  }
  static func playbackFile(_ file: URL) throws -> URL {
    // AVFoundation cannot decode all Telegram Ogg/Opus files. Convert a
    // private temporary copy locally; the attachment is never changed.
    if !["ogg", "oga", "opus", "flac", "webm"].contains(file.pathExtension.lowercased()),
      let probe = try? AVAudioPlayer(contentsOf: file), probe.duration.isFinite, probe.duration > 0
    {
      return file
    }
    let ff = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
    guard FileManager.default.isExecutableFile(atPath: ff.path) else {
      throw APIError(message: L("Этот формат звука не поддерживается"))
    }
    let out = file.deletingPathExtension().appendingPathExtension("playback.m4a")
    let p = Process()
    p.executableURL = ff
    p.arguments = [
      "-v", "error", "-nostdin", "-y", "-protocol_whitelist", "file,pipe", "-i", file.path, "-map",
      "0:a:0", "-vn", "-c:a", "aac", "-b:a", "128k", out.path,
    ]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
    guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: out.path) else {
      throw APIError(message: L("Не удалось открыть аудиофайл"))
    }
    return out
  }
  @MainActor static func open(_ ref: RefFile) async throws {
    guard ref.isPhoto || ref.isAudio || ref.isMovie || ref.fileExtension == "pdf" else {
      throw APIError(message: L("Этот формат можно сохранить, но не открывать автоматически."))
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "momentum-open-" + UUID().uuidString, isDirectory: true)
    let file = try await fetch(ref, in: folder)
    // The displayed name is sanitized and private to this local folder.
    let name = URL(fileURLWithPath: ref.attachmentName).lastPathComponent
    let target = folder.appendingPathComponent(name.isEmpty ? ref.attachment : name)
    let actual: URL
    if target != file && !FileManager.default.fileExists(atPath: target.path) {
      try FileManager.default.moveItem(at: file, to: target)
      actual = target
    } else {
      actual = file
    }
    guard NSWorkspace.shared.open(actual) else {
      throw APIError(message: L("Не найдено приложение для открытия файла"))
    }
  }
  @MainActor static func save(_ ref: RefFile) async throws {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = URL(fileURLWithPath: ref.attachmentName).lastPathComponent
    panel.canCreateDirectories = true
    guard panel.runModal() == .OK, let destination = panel.url else { return }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "momentum-save-" + UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = try await fetch(ref, in: folder)
    let granted = destination.startAccessingSecurityScopedResource()
    defer { if granted { destination.stopAccessingSecurityScopedResource() } }
    let data = try Data(contentsOf: source)
    try data.write(to: destination, options: .atomic)
  }
}

@MainActor final class RecordAudioPlayer: ObservableObject {
  @Published private(set) var currentID: String?
  @Published private(set) var playing = false
  @Published private(set) var loading = false
  @Published private(set) var duration: Double = 0
  @Published private(set) var elapsed: Double = 0
  @Published private(set) var failure: String?
  private var audio: AVAudioPlayer?
  private var loadingTask: Task<Void, Never>?
  private var timer: Timer?
  private var generation = UUID()
  private var folder: URL?
  func toggle(_ ref: RefFile) {
    if currentID == ref.id {
      if loading { return }
      if let audio {
        if audio.isPlaying {
          audio.pause()
          playing = false
        } else {
          if audio.currentTime >= max(0, audio.duration - 0.1) { audio.currentTime = 0 }
          playing = audio.play()
          failure = playing ? nil : L("Не удалось начать воспроизведение. Нажми ещё раз.")
          if playing { startClock() }
        }
        return
      }
    }
    stop()
    currentID = ref.id
    loading = true
    failure = nil
    let token = UUID()
    generation = token
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
      "momentum-voice-" + token.uuidString, isDirectory: true)
    folder = temp
    loadingTask = Task {
      do {
        let downloaded = try await RecordFileAccess.fetch(ref, in: temp)
        let playable = try await Task.detached(priority: .userInitiated) {
          try RecordFileAccess.playbackFile(downloaded)
        }.value
        guard !Task.isCancelled, token == generation else {
          try? FileManager.default.removeItem(at: temp)
          return
        }
        let p = try AVAudioPlayer(contentsOf: playable)
        p.prepareToPlay()
        guard p.duration.isFinite, p.duration > 0 else {
          throw APIError(message: L("Пустой аудиофайл"))
        }
        audio = p
        duration = p.duration
        elapsed = 0
        loading = false
        playing = p.play()
        failure = playing ? nil : L("Не удалось начать воспроизведение. Нажми ещё раз.")
        if playing { startClock() }
      } catch {
        guard token == generation else {
          try? FileManager.default.removeItem(at: temp)
          return
        }
        loading = false
        playing = false
        failure = error.localizedDescription
      }
    }
  }
  func seek(_ value: Double) {
    guard let audio, duration > 0 else { return }
    audio.currentTime = min(duration, max(0, value))
    elapsed = audio.currentTime
  }
  func stop() {
    generation = UUID()
    loadingTask?.cancel()
    loadingTask = nil
    audio?.stop()
    audio = nil
    timer?.invalidate()
    timer = nil
    currentID = nil
    playing = false
    loading = false
    duration = 0
    elapsed = 0
    failure = nil
    if let folder { try? FileManager.default.removeItem(at: folder) }
    folder = nil
  }
  private func startClock() {
    timer?.invalidate()
    let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.tick() }
    }
    timer = t
    RunLoop.main.add(t, forMode: .common)
  }
  private func tick() {
    guard let audio else { return }
    if playing && !audio.isPlaying {
      elapsed = duration
      playing = false
      timer?.invalidate()
      timer = nil
    } else {
      elapsed = audio.currentTime
    }
  }
}
struct RecordAudioRow: View {
  let ref: RefFile
  @ObservedObject var player: RecordAudioPlayer
  var retry: (() -> Void)?
  var onOpen: () -> Void
  var onSave: () -> Void
  private var selected: Bool { player.currentID == ref.id }
  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 11) {
        Button {
          player.toggle(ref)
        } label: {
          ZStack {
            Circle().fill(accent.opacity(0.14)).frame(width: 42, height: 42)
            if selected && player.loading {
              ProgressView().controlSize(.small)
            } else {
              Image(systemName: selected && player.playing ? "pause.fill" : "play.fill").font(
                .system(size: 16, weight: .semibold)
              ).foregroundStyle(accent)
            }
          }
        }.buttonStyle(.plain).accessibilityLabel(
          selected && player.playing ? L("Пауза") : L("Воспроизвести"))
        VStack(alignment: .leading, spacing: 4) {
          Text(ref.attachmentName).font(.system(size: 13, weight: .medium)).lineLimit(2)
          Text(
            ref.fileExtension.uppercased() + " · "
              + (selected && player.duration > 0 ? mediaTime(player.duration) : L("Аудио"))
          ).font(.caption).foregroundStyle(.secondary)
        }
        Spacer(minLength: 5)
        Menu {
          if let retry { Button(L("Распознать заново"), action: retry) }
          Button(L("Открыть файл"), action: onOpen)
          Button(L("Сохранить копию…"), action: onSave)
        } label: {
          Image(systemName: "ellipsis.circle").font(.system(size: 17)).foregroundStyle(.secondary)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      }
      if selected, player.duration > 0 {
        Slider(
          value: Binding(get: { player.elapsed }, set: { player.seek($0) }),
          in: 0...max(0.01, player.duration)
        ).tint(accent).accessibilityLabel(L("Позиция воспроизведения"))
        HStack {
          Text(mediaTime(player.elapsed))
          Spacer()
          Text(mediaTime(player.duration))
        }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      }
      if selected, let error = player.failure {
        Text(error).font(.caption).foregroundStyle(.orange)
      }
      if let caption = ref.caption, !caption.isEmpty {
        Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(
          horizontal: false, vertical: true)
      }
    }.padding(12).background(uiTone.opacity(0.045), in: RoundedRectangle(cornerRadius: 12)).overlay(
      RoundedRectangle(cornerRadius: 12).strokeBorder(hairline))
  }
}
struct RecordPhotoTile: View {
  let ref: RefFile
  let open: () -> Void
  var body: some View {
    Button(action: open) {
      VStack(alignment: .leading, spacing: 7) {
        GeometryReader { geo in
          ZStack {
            RoundedRectangle(cornerRadius: 10).fill(uiTone.opacity(0.04))
            AsyncImage(url: ref.mediaURL) { phase in
              switch phase {
              case .success(let image):
                image.resizable().scaledToFill().frame(
                  width: geo.size.width, height: geo.size.height
                ).clipped()
              case .failure: Image(systemName: "photo").font(.title2).foregroundStyle(.secondary)
              default: ProgressView().controlSize(.small)
              }
            }
          }.frame(width: geo.size.width, height: geo.size.height).clipped().clipShape(
            RoundedRectangle(cornerRadius: 10))
        }.frame(height: 142)
        Text((ref.caption?.isEmpty == false ? ref.caption : nil) ?? ref.attachmentName).font(
          .caption
        ).foregroundStyle(.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
      }.contentShape(Rectangle())
    }.buttonStyle(.plain).help(L("Открыть фотографию")).accessibilityLabel(ref.attachmentName)
  }
}
struct RecordGallery: View {
  let photos: [RefFile]
  @Binding var index: Int
  let close: () -> Void
  let save: (RefFile) -> Void
  @State private var zoom: CGFloat = 1
  var current: RefFile { photos[min(max(0, index), photos.count - 1)] }
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Button(action: close) { Label(L("Назад"), systemImage: "chevron.left") }.buttonStyle(
          MomentumGlassStyle()
        ).keyboardShortcut(.cancelAction)
        VStack(alignment: .leading, spacing: 4) {
          Text(current.attachmentName).font(.subheadline.weight(.semibold)).lineLimit(1)
          Text(LT("{0} из {1}", ["\(index+1)", "\(photos.count)"])).font(.caption).foregroundStyle(
            .secondary)
        }
        Spacer()
        Button {
          zoom = max(1, zoom - 0.5)
        } label: {
          Image(systemName: "minus.magnifyingglass")
        }.buttonStyle(MomentumGlassStyle()).disabled(zoom <= 1)
        Button {
          zoom = 1
        } label: {
          Text("\(Int(zoom*100))%").monospacedDigit()
        }.buttonStyle(MomentumGlassStyle()).help(L("Вписать в окно"))
        Button {
          zoom = min(4, zoom + 0.5)
        } label: {
          Image(systemName: "plus.magnifyingglass")
        }.buttonStyle(MomentumGlassStyle()).disabled(zoom >= 4)
        Button {
          save(current)
        } label: {
          Image(systemName: "square.and.arrow.down")
        }.buttonStyle(MomentumGlassStyle()).help(L("Сохранить оригинал"))
      }.padding(.horizontal, 24).padding(.vertical, 16)
      Line()
      ZStack {
        GeometryReader { geo in
          ScrollView([.horizontal, .vertical], showsIndicators: zoom > 1) {
            AsyncImage(url: current.mediaURL) { phase in
              switch phase {
              case .success(let image): image.resizable().scaledToFit()
              case .failure:
                EmptyWorkspace(
                  title: L("Не удалось открыть изображение"), symbol: "photo.badge.exclamationmark",
                  detail: L("Оригинал можно сохранить кнопкой сверху."))
              default: ProgressView()
              }
            }.frame(width: max(1, geo.size.width * zoom), height: max(1, geo.size.height * zoom))
              .id(current.id)
          }.defaultScrollAnchor(.center)
        }.padding(20)
        HStack {
          Button {
            move(-1)
          } label: {
            Image(systemName: "chevron.left").font(.title3).padding(10)
          }.buttonStyle(MomentumGlassStyle()).disabled(index == 0)
          Spacer()
          Button {
            move(1)
          } label: {
            Image(systemName: "chevron.right").font(.title3).padding(10)
          }.buttonStyle(MomentumGlassStyle()).disabled(index + 1 >= photos.count)
        }.padding(12)
      }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.65))
      if let caption = current.caption, !caption.isEmpty {
        Text(caption).font(.callout).textSelection(.enabled).padding(12).frame(maxWidth: .infinity)
      }
      if photos.count > 1 {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 9) {
            ForEach(Array(photos.enumerated()), id: \.element.id) { i, ref in
              Button {
                index = i
                zoom = 1
              } label: {
                AsyncImage(url: ref.mediaURL) { im in
                  im.resizable().scaledToFill()
                } placeholder: {
                  ProgressView().controlSize(.small)
                }.frame(width: 76, height: 52).clipped().clipShape(
                  RoundedRectangle(cornerRadius: 6)
                ).overlay(
                  RoundedRectangle(cornerRadius: 6).strokeBorder(
                    i == index ? accent : .clear, lineWidth: 2))
              }.buttonStyle(.plain)
            }
          }.padding(10)
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(ink)
      .onKeyPress(.leftArrow) {
        move(-1)
        return .handled
      }
      .onKeyPress(.rightArrow) {
        move(1)
        return .handled
      }
  }
  private func move(_ step: Int) {
    index = min(photos.count - 1, max(0, index + step))
    zoom = 1
  }
}
