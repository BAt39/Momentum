import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct WorkspaceBackdrop: View {
  @Environment(\.colorScheme) private var scheme
  @AppStorage("momentumBackgroundEnabled") var enabled = true
  @AppStorage("momentumBackgroundPath") var path = ""
  @AppStorage("momentumBackgroundDarkness") var darkness = 0.77
  @AppStorage("momentumBackgroundPosition") var position = "right"
  var url: URL {
    path.isEmpty ? rootDir.appendingPathComponent("web/hero.jpg") : URL(fileURLWithPath: path)
  }
  var alignment: Alignment {
    position == "left" ? .leading : position == "center" ? .center : .trailing
  }
  var body: some View {
    GeometryReader { geo in
      ZStack {
        ink
        if enabled, let image = NSImage(contentsOf: url) {
          Image(nsImage: image).resizable().scaledToFill()
            .frame(width: geo.size.width, height: geo.size.height, alignment: alignment).clipped()
            .saturation(scheme == .light ? 0.35 : 1)
            .opacity(scheme == .light ? max(0.03, (1 - darkness) * 0.38) : max(0.06, 1 - darkness))
            .mask(
              LinearGradient(
                stops: [
                  .init(color: .clear, location: 0),
                  .init(color: .white.opacity(0.18), location: 0.28),
                  .init(color: .white, location: 0.7), .init(color: .white, location: 1),
                ], startPoint: position == "left" ? .trailing : .leading,
                endPoint: position == "left" ? .leading : .trailing)
            )
          LinearGradient(
            colors: [ink.opacity(0.15), .clear, ink.opacity(0.76)], startPoint: .top,
            endPoint: .bottom)
        }
      }
      .frame(width: geo.size.width, height: geo.size.height).clipped()
    }.allowsHitTesting(false).accessibilityHidden(true)
  }
}
struct AppearanceSettings: View {
  @AppStorage(momentumThemeKey) private var theme = "dark"
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("momentum.profile.welcomeEnabled.v1") private var welcomeEnabled = true
  @AppStorage("momentumBackgroundEnabled") var enabled = true
  @AppStorage("momentumBackgroundPath") var path = ""
  @AppStorage("momentumBackgroundDarkness") var darkness = 0.77
  @AppStorage("momentumBackgroundPosition") var position = "right"
  @State var picking = false
  @State var error: String?
  var body: some View {
    VStack(alignment: .leading, spacing: 19) {
      Text(momentumIsEnglish() ? "Appearance" : "Оформление").font(.title2.weight(.semibold))
      HStack(spacing: 16) {
        ThemeChoiceTile(
          title: momentumIsEnglish() ? "Dark" : "Тёмная", light: false, selected: theme != "light"
        ) { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.30)) { theme = "dark" } }
        ThemeChoiceTile(
          title: momentumIsEnglish() ? "Light" : "Светлая", light: true, selected: theme == "light"
        ) { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.30)) { theme = "light" } }
      }
      Line()
      Text(L("Фон рабочего пространства")).font(.title2.weight(.semibold))
      ZStack(alignment: .bottomLeading) {
        WorkspaceBackdrop()
        VStack(alignment: .leading, spacing: 5) {
          Text("Momentum").font(.title2.weight(.semibold))
          Text(L("Предпросмотр затемнения")).font(.caption).foregroundStyle(.secondary)
        }.padding(19)
      }.frame(height: 175).clipShape(RoundedRectangle(cornerRadius: 15)).overlay(
        RoundedRectangle(cornerRadius: 15).stroke(hairline))
      Toggle(L("Показывать фон"), isOn: $enabled).toggleStyle(.switch)
      HStack {
        Button {
          picking = true
        } label: {
          Label(L("Выбрать фотографию"), systemImage: "photo")
        }.buttonStyle(MomentumGlassStyle())
        Spacer()
        Button(L("Вернуть стандартную")) {
          path = ""
          darkness = 0.77
          position = "right"
        }.buttonStyle(.plain).foregroundStyle(.secondary)
      }
      HStack {
        Text(L("Затемнение"))
        Slider(value: $darkness, in: 0.35...0.94)
        Text("\(Int(darkness*100))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 45)
      }
      MomentumTabs(
        selection: $position,
        items: [("left", L("Слева")), ("center", L("По центру")), ("right", L("Справа"))],
        compact: true)
      if let error { Text(error).font(.caption).foregroundStyle(.orange) }
      Text(
        L(
          "Фотография хранится только на этом Mac. Текст и элементы управления остаются поверх затемнения."
        )
      ).font(.caption).foregroundStyle(.secondary)
      Line()
      Toggle(
        momentumIsEnglish() ? "Welcome on launch" : "Приветствие при запуске", isOn: $welcomeEnabled
      ).toggleStyle(.switch)
    }.fileImporter(isPresented: $picking, allowedContentTypes: [.image]) { r in
      guard case .success(let url) = r else { return }
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      do {
        guard let image = NSImage(contentsOf: url), let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:])
        else { throw APIError(message: L("Не удалось открыть фотографию")) }
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
          "Library/Application Support/Momentum/appearance")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent("background-" + UUID().uuidString + ".png")
        try png.write(to: dest, options: .atomic)
        path = dest.path
        enabled = true
        error = nil
      } catch { self.error = error.localizedDescription }
    }
  }
}

struct ThemeChoiceTile: View {
  let title: String
  let light: Bool
  let selected: Bool
  var choose: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private var base: Color { Color(hex: light ? "F3F4F1" : "07070A") }
  private var card: Color { Color(hex: light ? "FFFFFF" : "16181B") }
  private var tone: Color { Color(hex: light ? "242923" : "F3F4F1") }
  private var green: Color { Color(hex: light ? "2D7350" : "A6CCB2") }
  var body: some View {
    Button(action: choose) {
      VStack(alignment: .leading, spacing: 9) {
        HStack(spacing: 0) {
          VStack(alignment: .leading, spacing: 7) {
            Text("m.").font(.system(size: 15, weight: .semibold)).foregroundStyle(tone)
            ForEach(0..<4) { i in
              HStack(spacing: 5) {
                Circle().fill(i == 1 ? green : tone.opacity(0.25)).frame(width: 4, height: 4)
                Capsule().fill(tone.opacity(i == 1 ? 0.55 : 0.20)).frame(
                  width: i == 1 ? 24 : 18, height: 3)
              }
            }
            Spacer(minLength: 0)
          }.padding(9).frame(width: 62, alignment: .leading).background(
            card.opacity(light ? 0.8 : 0.72))
          Rectangle().fill(tone.opacity(0.10)).frame(width: 1)
          VStack(alignment: .leading, spacing: 7) {
            Capsule().fill(tone.opacity(0.75)).frame(width: 42, height: 7)
            Capsule().fill(tone.opacity(0.24)).frame(width: 65, height: 4)
            HStack(spacing: 6) {
              RoundedRectangle(cornerRadius: 4).fill(card).overlay(
                RoundedRectangle(cornerRadius: 4).strokeBorder(tone.opacity(0.12))
              ).frame(height: 38)
              RoundedRectangle(cornerRadius: 4).fill(green.opacity(0.18)).overlay(
                alignment: .bottomLeading
              ) { Capsule().fill(green).frame(width: 20, height: 3).padding(5) }.frame(height: 38)
            }
            Spacer(minLength: 0)
          }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(base)
        }.frame(height: 102).clipShape(RoundedRectangle(cornerRadius: 10)).overlay(
          RoundedRectangle(cornerRadius: 10).strokeBorder(
            selected ? accent : hairline, lineWidth: selected ? 1.5 : 1))
        HStack {
          Text(title).font(.system(size: 13, weight: .medium))
          Spacer()
          Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.system(size: 15))
            .foregroundStyle(selected ? accent : muted)
        }
      }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : []).animation(
      reduceMotion ? nil : .easeInOut(duration: 0.22), value: selected)
  }
}
