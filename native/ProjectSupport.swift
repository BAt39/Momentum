import Foundation
import SwiftUI

private func releaseCopy(_ ru: String, _ en: String) -> String { momentumIsEnglish() ? en : ru }

/// Follow no API redirects, including redirects to credential-bearing or non-official endpoints.
private final class ReleaseRedirectPolicy: NSObject, URLSessionTaskDelegate {
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }
}

@MainActor final class ReleaseUpdateMonitor: ObservableObject {
  static let shared = ReleaseUpdateMonitor()
  private let defaults: UserDefaults
  private let installed: MomentumReleaseVersion?
  @Published private(set) var latest: MomentumReleaseVersion?
  @Published private(set) var checking = false
  @Published private(set) var unavailable = false
  @Published private(set) var checked = false
  private var lastAttempt: Date?
  private var lastSuccess: Date?
  private let interval: TimeInterval = 6 * 60 * 60
  private let manualThrottle: TimeInterval = 60
  var installedLabel: String { installed?.label ?? "—" }
  var availableTag: String? {
    guard let installed, let latest, latest > installed else { return nil }
    return latest.label
  }
  private var compatiblePlatform: Bool {
    #if arch(arm64)
    return ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
    #else
    return false
    #endif
  }

  init(defaults: UserDefaults = .standard, bundle: Bundle = .main) {
    self.defaults = defaults
    installed = MomentumReleaseVersion.installed(short: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
      tag: bundle.object(forInfoDictionaryKey: "MomentumReleaseTag") as? String)
    if let date = defaults.object(forKey: "momentum.release.lastSuccess.v1") as? Date,
      date <= Date(), Date().timeIntervalSince(date) < 7 * 24 * 60 * 60 {
      lastSuccess = date
      latest = defaults.string(forKey: "momentum.release.latest.v1").flatMap(MomentumReleaseVersion.init)
      checked = latest != nil
    }
  }

  func check(manual: Bool = false) async {
    #if RECAP_PREVIEW
    return
    #else
    guard compatiblePlatform, installed != nil, !checking else { return }
    let now = Date()
    if let lastAttempt, now.timeIntervalSince(lastAttempt) < (manual ? manualThrottle : 15 * 60) { return }
    if !manual, let lastSuccess, now.timeIntervalSince(lastSuccess) < interval { return }
    lastAttempt = now; checking = true
    defer { checking = false }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 10
    configuration.timeoutIntervalForResource = 15
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCredentialStorage = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    let session = URLSession(configuration: configuration, delegate: ReleaseRedirectPolicy(), delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    var request = URLRequest(url: MomentumPublicLinks.releases)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("Momentum", forHTTPHeaderField: "User-Agent")
    do {
      let (data, response) = try await session.data(for: request)
      guard let result = response as? HTTPURLResponse, result.statusCode == 200,
        result.url == MomentumPublicLinks.releases, data.count <= 2_000_000,
        let newest = try MomentumGitHubRelease.latest(in: data, compatiblePlatform: compatiblePlatform) else {
        unavailable = true
        return
      }
      latest = newest; checked = true; unavailable = false
      lastSuccess = Date()
      defaults.set(lastSuccess, forKey: "momentum.release.lastSuccess.v1")
      defaults.set(newest.label, forKey: "momentum.release.latest.v1")
    } catch is CancellationError {
      // Closing a window may cancel a check; don't replace a useful cached result.
    } catch {
      unavailable = true
    }
    #endif
  }
}

struct ReleaseStatusPanel: View {
  @ObservedObject var monitor: ReleaseUpdateMonitor
  @Environment(\.openURL) private var openURL
  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      HStack(alignment: .top, spacing: 12) {
        Image(systemName: monitor.availableTag == nil ? "arrow.trianglehead.clockwise.rotate.90" : "arrow.down.circle.fill")
          .font(.system(size: 19, weight: .medium)).foregroundStyle(accent).frame(width: 24)
        VStack(alignment: .leading, spacing: 5) {
          Text(releaseCopy("Обновления", "Updates")).font(.headline)
          Text(description).font(.system(size: 12.5)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
          Text(releaseCopy("Установлено: ", "Installed: ") + monitor.installedLabel)
            .font(.caption).monospacedDigit().foregroundStyle(muted)
        }
        Spacer(minLength: 10)
        if monitor.checking { ProgressView().controlSize(.small).padding(.top, 2) }
      }
      HStack(spacing: 9) {
        Button(releaseCopy("Проверить", "Check for updates")) { Task { await monitor.check(manual: true) } }
          .buttonStyle(MomentumGlassStyle()).disabled(monitor.checking)
        if monitor.availableTag != nil {
          Button { openURL(MomentumPublicLinks.website) } label: {
            Label(releaseCopy("На сайт", "Visit website"), systemImage: "arrow.up.right")
          }.buttonStyle(MomentumPrimaryStyle())
        }
      }.padding(.leading, 36)
    }
  }
  private var description: String {
    if let tag = monitor.availableTag {
      return monitor.unavailable
        ? releaseCopy("Последняя известная новая версия: \(tag).", "Last known update: \(tag).")
        : releaseCopy("Доступна версия \(tag). Скачивание и установка — только по твоему решению.",
          "Version \(tag) is available. You choose when to download and install.")
    }
    if monitor.checking { return releaseCopy("Проверяем новые версии…", "Checking for new versions…") }
    if monitor.unavailable { return releaseCopy("Не удалось проверить обновления. Попробуй позже.", "Couldn't check for updates. Try again later.") }
    if monitor.checked { return releaseCopy("У тебя актуальная версия.", "You're on the latest version.") }
    return releaseCopy("Новые версии проверяются автоматически.", "New versions are checked automatically.")
  }
}

struct ProjectSupportAction: View {
  var openSupport: (() -> Void)? = nil
  @State private var show = false
  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: "heart").font(.system(size: 19, weight: .medium)).foregroundStyle(accent).frame(width: 24)
      VStack(alignment: .leading, spacing: 5) {
        Text(releaseCopy("Поддержать проект", "Support the project")).font(.headline)
        Text(releaseCopy("Momentum остаётся бесплатным. Поддержка — только по желанию.",
          "Momentum stays free. Support is entirely optional.")).font(.system(size: 12.5))
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 10)
      Button(releaseCopy("Поддержать", "Support")) {
        if let openSupport { openSupport() } else { show = true }
      }.buttonStyle(MomentumGlassStyle())
    }.momentumSheet(isPresented: $show) { ProjectSupportPanel(close: { show = false }) }
  }
}

struct ProjectSupportPanel: View {
  var close: () -> Void
  @Environment(\.openURL) private var openURL
  @State private var preset = 5
  @State private var customAmount = ""
  private var amount: Int? { preset == 0 ? MomentumPublicLinks.supportCents(customAmount) : preset * 100 }
  var body: some View {
    VStack(alignment: .leading, spacing: 19) {
      MomentumModalHeader(title: releaseCopy("Поддержать Momentum", "Support Momentum"), close: close)
      VStack(alignment: .leading, spacing: 7) {
        Text(releaseCopy("Делаем Momentum лучше.", "Make Momentum better.")).font(.system(size: 26, weight: .semibold)).tracking(-0.7)
        Text(releaseCopy("Если проект помогает тебе, можешь поддержать его развитие. Все функции остаются бесплатными.",
          "If this project helps you, you can support its development. Every feature remains free."))
          .font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 10) {
        ForEach([1, 5, 10, 0], id: \.self) { value in
          Button { preset = value } label: {
            HStack(spacing: 5) {
              Text(value == 0 ? releaseCopy("Своя", "Custom") : "$\(value)")
              if preset == value { Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)) }
            }.font(.system(size: 14, weight: .medium)).frame(maxWidth: .infinity, minHeight: 40)
              .background(preset == value ? accent.opacity(0.10) : surface, in: RoundedRectangle(cornerRadius: 9))
              .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(preset == value ? accent.opacity(0.5) : hairline))
              .foregroundStyle(preset == value ? accent : uiTone.opacity(0.9))
          }.buttonStyle(.plain).accessibilityAddTraits(preset == value ? .isSelected : [])
        }
      }
      if preset == 0 {
        VStack(alignment: .leading, spacing: 6) {
          TextField(releaseCopy("Сумма в USD", "Amount in USD"), text: $customAmount).textFieldStyle(.roundedBorder)
          Text(releaseCopy("От $1 до $10 000, до двух знаков после запятой.", "From $1 to $10,000, up to two decimal places."))
            .font(.caption).foregroundStyle(.secondary)
        }
      }
      Label(releaseCopy("Приём платежей пока не подключён. Деньги не будут списаны; откроется только страница поддержки.",
        "Payments aren't set up yet. Nothing will be charged; only the support page will open."), systemImage: "info.circle")
        .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
      Line()
      HStack {
        Button(releaseCopy("Не сейчас", "Not now"), action: close).keyboardShortcut(.cancelAction).buttonStyle(MomentumGlassStyle())
        Spacer()
        Button {
          guard let amount, let url = MomentumPublicLinks.support(amountCents: amount) else { return }
          openURL(url); close()
        } label: { Label(releaseCopy("На сайт", "Visit website"), systemImage: "arrow.up.right") }
          .buttonStyle(MomentumPrimaryStyle()).disabled(amount == nil)
      }
    }.padding(28).frame(width: 470).background(ink)
  }
}
