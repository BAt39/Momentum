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

struct ProjectSupportButton: View {
  var action: () -> Void
  var body: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        Image(systemName: "heart").font(.system(size: 14, weight: .medium)).foregroundStyle(accent)
        Text(releaseCopy("Поддержать автора", "Support the creator"))
          .font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
        Spacer(minLength: 4)
        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(muted)
      }
      .foregroundStyle(uiTone).padding(.horizontal, 12).frame(height: 40)
      .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
    .buttonStyle(MomentumGlassStyle())
    .accessibilityLabel(releaseCopy("Поддержать автора", "Support the creator"))
  }
}

struct ProjectSupportPanel: View {
  var close: () -> Void
  @Environment(\.openURL) private var openURL
  @State private var enteredAmount = "5"
  private var amount: Int? { MomentumPublicLinks.supportCents(enteredAmount) }
  private let panelTone = Color(hex: "E9ECE9")
  var body: some View {
    VStack(alignment: .leading, spacing: 19) {
      MomentumModalHeader(title: releaseCopy("Поддержать автора", "Support the creator"), close: close)
      Text(releaseCopy("Momentum бесплатен. Если он помогает тебе, можешь поддержать его развитие.",
        "Momentum is free. If it helps you, you can support its development."))
        .font(.system(size: 13)).foregroundStyle(Color(hex: "A6ABA7"))
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 0) {
        ForEach([1, 5, 10], id: \.self) { value in
          Button { enteredAmount = String(value) } label: {
            Text("$\(value)").font(.system(size: 18, weight: .medium)).frame(maxWidth: .infinity, minHeight: 44)
              .foregroundStyle(amount == value * 100 ? panelTone : Color(hex: "939895"))
              .overlay(alignment: .bottom) {
                Capsule().fill(amount == value * 100 ? Color(hex: "A6CCB2") : .clear).frame(width: 38, height: 2)
              }
              .contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityAddTraits(amount == value * 100 ? .isSelected : [])
        }
      }.overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(releaseCopy("Сумма", "Amount")); Spacer(); Text("USD")
        }.font(.caption).foregroundStyle(Color(hex: "A6ABA7"))
        HStack(spacing: 10) {
          Text("$").foregroundStyle(Color(hex: "969B97"))
          TextField("0.00", text: $enteredAmount).textFieldStyle(.plain).foregroundStyle(panelTone)
            .font(.system(size: 20, weight: .medium, design: .monospaced))
            .accessibilityLabel(releaseCopy("Сумма в USD", "Amount in USD"))
        }.padding(12).background(Color(hex: "08090A"), in: RoundedRectangle(cornerRadius: 9))
          .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.12)))
      }
      Text(amount == nil ? releaseCopy("Введите сумму от $1 до $10 000.", "Enter an amount from $1 to $10,000.") :
        releaseCopy("Платежи пока недоступны. Списаний не будет.", "Payments coming soon. No charge."))
        .font(.caption).foregroundStyle(Color(hex: "969B97"))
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
    }.padding(25).frame(width: 414).foregroundStyle(panelTone)
      .background(Color(hex: "0B0C0D")).environment(\.colorScheme, .dark)
  }
}
