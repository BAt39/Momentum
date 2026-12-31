import AppKit
import CryptoKit
import Network
import Security
import SwiftUI

// X OAuth user lookup is intentionally read-only. Publishing remains an explicit
// action in X's own composer, and private Momentum task names never enter its URL.
private func xCopy(_ ru: String, _ en: String) -> String { momentumIsEnglish() ? en : ru }

enum MomentumXShare {
  static func composerURL(text: String) -> URL? {
    var url = URLComponents(string: "https://x.com/intent/tweet")
    url?.queryItems = [URLQueryItem(name: "text", value: text)]
    return url?.url
  }
  @MainActor static func openComposer(for file: URL, text: String = "Momentum.") {
    guard file.isFileURL, FileManager.default.fileExists(atPath: file.path),
      let destination = composerURL(text: text)
    else { return }
    // User chose export and X in Momentum. X web intents cannot attach a
    // local file; reveal it and open the user-controlled composer.
    NSWorkspace.shared.activateFileViewerSelecting([file])
    NSWorkspace.shared.open(destination)
  }
}

private struct XProfile: Codable {
  let id: String
  let name: String
  let username: String
}
private struct XProfileEnvelope: Decodable { let data: XProfile }
private struct XToken: Codable {
  let access_token: String
  let refresh_token: String?
  let expires_in: Int?
  let token_type: String?
}

private enum XFailure: Error, LocalizedError {
  case setup, invalidCallback, timeout, denied
  case server(Int)
  case storage, cancelled
  var errorDescription: String? {
    switch self {
    case .setup:
      return xCopy(
        "Проверь OAuth 2.0 Client ID и адрес возврата в X Developer Console.",
        "Check the OAuth 2.0 Client ID and callback URL in X Developer Console.")
    case .invalidCallback:
      return xCopy(
        "Некорректный ответ авторизации. Попробуй снова.",
        "Invalid authorization response. Try again.")
    case .timeout:
      return xCopy("Время ожидания истекло. Попробуй снова.", "Authorization timed out. Try again.")
    case .denied: return xCopy("Авторизация X отменена.", "X authorization was declined.")
    case .server(let status):
      return xCopy(
        "X API вернул ошибку \(status). Проверь авторизацию и доступ приложения к API.",
        "X API returned \(status). Check authorization and the app's API access.")
    case .storage:
      return xCopy(
        "Не удалось сохранить данные авторизации в Связке ключей.",
        "Could not save credentials in Keychain.")
    case .cancelled: return xCopy("Подключение отменено.", "Connection cancelled.")
    }
  }
}

// Beta runs completely without paid X API access. OAuth stays available
// for a future developer-enabled release but is never entered in free mode.
enum MomentumXAPIMode {
  static var enabled: Bool {
    Bundle.main.object(forInfoDictionaryKey: "MomentumXAPIEnabled") as? Bool == true
  }
}
enum MomentumXLocalProfile {
  static let storageKey = "momentum.x.localHandle.v1"
  static func handle(_ input: String) -> String? {
    var v = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if v.hasPrefix("https://") || v.hasPrefix("http://") || v.lowercased().hasPrefix("x.com/")
      || v.lowercased().hasPrefix("twitter.com/")
    {
      if !v.contains("://") { v = "https://" + v }
      guard let u = URLComponents(string: v), let host = u.host?.lowercased(),
        ["x.com", "www.x.com", "twitter.com", "www.twitter.com"].contains(host), u.user == nil,
        u.password == nil, u.port == nil
      else { return nil }
      let pieces = u.path.split(separator: "/")
      guard pieces.count == 1 else { return nil }
      v = String(pieces[0])
    }
    if v.hasPrefix("@") { v.removeFirst() }
    guard v.range(of: #"^[A-Za-z0-9_]{1,15}$"#, options: .regularExpression) != nil,
      ![
        "home", "explore", "notifications", "messages", "settings", "search", "i", "intent",
        "login", "signup", "compose", "tos", "privacy",
      ].contains(v.lowercased())
    else { return nil }
    return v
  }
  static func profileURL(_ input: String) -> URL? {
    handle(input).flatMap { URL(string: "https://x.com/" + $0) }
  }
  static func greeting(_ input: String) -> String { handle(input).map { "@" + $0 } ?? "" }
}
enum MomentumXOAuth {
  // Public native-app identifier supplied once by the developer at build time.
  // The existing local identifier is accepted only for migration of prior builds.
  static var configuredClientID: String {
    guard MomentumXAPIMode.enabled else { return "" }
    return [
      (Bundle.main.object(forInfoDictionaryKey: "MomentumXOAuthClientID") as? String),
      ProcessInfo.processInfo.environment["MOMENTUM_X_CLIENT_ID"],
      UserDefaults.standard.string(forKey: "momentum.x.clientID.v1"),
    ]
    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
    .first { !$0.isEmpty } ?? ""
  }
  static func greetingName(profileData: Data) -> String {
    guard let profile = try? JSONDecoder().decode(XProfile.self, from: profileData),
      !profile.id.isEmpty, !profile.username.isEmpty
    else { return "" }
    let name = WelcomeGreeting.nickname(profile.name)
    return name.isEmpty ? WelcomeGreeting.nickname(profile.username) : name
  }

  static let redirect = "http://127.0.0.1:8766/x/callback"
  static let scope = "tweet.read users.read offline.access"
  static func random() -> String {
    var bytes = [UInt8](repeating: 0, count: 32)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
      // Two random UUIDs supply a high entropy fallback without exposing any credentials.
      return UUID().uuidString.replacingOccurrences(of: "-", with: "")
        + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }
    return base64URL(Data(bytes))
  }
  static func base64URL(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
  static func challenge(_ verifier: String) -> String {
    base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
  }
  static func authorize(clientID: String, state: String, verifier: String) -> URL? {
    var p = URLComponents(string: "https://x.com/i/oauth2/authorize")
    p?.queryItems = [
      .init(name: "response_type", value: "code"), .init(name: "client_id", value: clientID),
      .init(name: "redirect_uri", value: redirect), .init(name: "scope", value: scope),
      .init(name: "state", value: state), .init(name: "code_challenge", value: challenge(verifier)),
      .init(name: "code_challenge_method", value: "S256"),
    ]
    return p?.url
  }
  static func form(_ fields: [String: String]) -> Data {
    // application/x-www-form-urlencoded requires plus itself to be escaped.
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
    func part(_ s: String) -> String {
      s.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
    return Data(
      fields.sorted(by: { $0.key < $1.key }).map { "\(part($0.key))=\(part($0.value))" }.joined(
        separator: "&"
      ).utf8)
  }
  static func callbackCode(target: String, state: String) throws -> String {
    guard target.hasPrefix("/x/callback?"),
      let pieces = URLComponents(string: "http://127.0.0.1:8766" + target),
      pieces.path == "/x/callback", let q = pieces.queryItems,
      q.filter({ $0.name == "state" }).count == 1,
      q.first(where: { $0.name == "state" })?.value == state
    else { throw XFailure.invalidCallback }
    if q.contains(where: { $0.name == "error" }) { throw XFailure.denied }
    guard q.filter({ $0.name == "code" }).count == 1,
      let code = q.first(where: { $0.name == "code" })?.value, !code.isEmpty
    else { throw XFailure.invalidCallback }
    return code
  }
}

private enum XKeychain {
  static let service = "Momentum.X.OAuth2"
  static let account = "connected-profile"
  static var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service, kSecAttrAccount as String: account,
    ]
  }
  static func save(_ token: XToken) throws {
    let data = try JSONEncoder().encode(token)
    let attrs = [kSecValueData as String: data]
    var status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
    if status == errSecItemNotFound {
      var item = query
      item[kSecValueData as String] = data
      status = SecItemAdd(item as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw XFailure.storage }
  }
  static func load() -> XToken? {
    var q = query
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data
    else { return nil }
    return try? JSONDecoder().decode(XToken.self, from: d)
  }
  static func clear() throws {
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw XFailure.storage }
  }
}

@MainActor private final class XLoopback {
  let state: String
  private var listener: NWListener?
  private var completion: ((Result<String, Error>) -> Void)?
  private var timer: Task<Void, Never>?
  private var connections: [NWConnection] = []
  init(state: String) { self.state = state }
  func open(url: URL, complete: @escaping (Result<String, Error>) -> Void) throws {
    let params = NWParameters.tcp
    params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 8766)
    let l = try NWListener(using: params)
    listener = l
    completion = complete
    l.stateUpdateHandler = { [weak self] status in
      Task { @MainActor in
        guard let self, self.listener != nil else { return }
        switch status {
        case .ready:
          if !NSWorkspace.shared.open(url) { self.finish(.failure(XFailure.setup)) }
        case .failed(let error): self.finish(.failure(error))
        default: break
        }
      }
    }
    l.newConnectionHandler = { [weak self] connection in
      Task { @MainActor in
        guard let self, self.listener != nil else {
          connection.cancel()
          return
        }
        self.connections.append(connection)
        connection.start(queue: .main)
        self.receive(connection, accumulated: Data())
      }
    }
    l.start(queue: .main)
    timer = Task { @MainActor [weak self] in
      do { try await Task.sleep(nanoseconds: 180_000_000_000) } catch { return }
      self?.finish(.failure(XFailure.timeout))
    }
  }
  private func receive(_ connection: NWConnection, accumulated: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) {
      [weak self] data, _, done, _ in
      Task { @MainActor in
        guard let self, self.listener != nil else {
          connection.cancel()
          return
        }
        let buffer = accumulated + (data ?? Data())
        guard buffer.count <= 16_384, let header = String(data: buffer, encoding: .utf8) else {
          connection.cancel()
          return
        }
        if !header.contains("\r\n\r\n") {
          if done { connection.cancel() } else { self.receive(connection, accumulated: buffer) }
          return
        }
        let first = header.components(separatedBy: "\r\n").first?.split(separator: " ") ?? []
        guard first.count >= 2, first[0] == "GET" else {
          self.respond(connection, "Invalid request", 400)
          return
        }
        let target = String(first[1])
        do {
          let code = try MomentumXOAuth.callbackCode(target: target, state: self.state)
          self.respond(connection, "Authorization received. You can return to Momentum.", 200) {
            self.finish(.success(code))
          }
        } catch XFailure.denied {
          self.respond(connection, "Authorization declined. Return to Momentum.", 200) {
            self.finish(.failure(XFailure.denied))
          }
        } catch {
          // Ignore arbitrary requests or invalid state; never consume the pending login.
          self.respond(connection, "Invalid callback", 400)
        }
      }
    }
  }
  private func respond(
    _ connection: NWConnection, _ message: String, _ status: Int, then: (() -> Void)? = nil
  ) {
    let body = Data(
      ("<!doctype html><meta charset=utf-8><title>Momentum</title><p>" + message + "</p>").utf8)
    let response =
      Data(
        "HTTP/1.1 \(status) \(status==200 ? "OK":"Bad Request")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
          .utf8) + body
    connection.send(
      content: response,
      completion: .contentProcessed { [weak self] _ in
        Task { @MainActor in
          connection.cancel()
          self?.connections.removeAll { $0 === connection }
          then?()
        }
      })
  }
  func cancel() { finish(.failure(XFailure.cancelled)) }
  private func finish(_ result: Result<String, Error>) {
    guard let complete = completion else { return }
    completion = nil
    listener?.cancel()
    listener = nil
    timer?.cancel()
    timer = nil
    connections.forEach { $0.cancel() }
    connections = []
    complete(result)
  }
}

@MainActor private final class XAccount: ObservableObject {
  @Published var busy = false
  @Published var error = ""
  @Published var profile: XProfile?
  private let defaults = UserDefaults.standard
  private let profileKey = "momentum.x.profile.v1"
  private var loop: XLoopback?
  private var clientID = ""
  private var operation: Task<Void, Never>?
  init() {
    if let data = defaults.data(forKey: profileKey) {
      profile = try? JSONDecoder().decode(XProfile.self, from: data)
    }
  }
  func connect(clientID: String) {
    let client = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !busy, !client.isEmpty else { return }
    error = ""
    busy = true
    let state = MomentumXOAuth.random()
    let verifier = MomentumXOAuth.random()
    guard
      let authorize = MomentumXOAuth.authorize(clientID: client, state: state, verifier: verifier)
    else {
      fail(XFailure.setup)
      return
    }
    self.clientID = client
    let callback = XLoopback(state: state)
    loop = callback
    do {
      try callback.open(url: authorize) { [weak self] result in
        guard let self else { return }
        self.loop = nil
        switch result {
        case .failure(let e): self.fail(e)
        case .success(let code):
          self.operation = Task { @MainActor in
            do {
              let token = try await self.tokenRequest([
                "code": code, "grant_type": "authorization_code", "client_id": client,
                "redirect_uri": MomentumXOAuth.redirect, "code_verifier": verifier,
              ])
              let p = try await self.lookup(token)
              try Task.checkCancellation()
              try XKeychain.save(token)
              self.save(p)
              self.busy = false
            } catch { self.fail(error) }
          }
        }
      }
    } catch {
      loop = nil
      fail(error)
    }
  }
  func cancel() {
    loop?.cancel()
    operation?.cancel()
  }
  func refresh(clientID: String) {
    guard !busy else { return }
    error = ""
    busy = true
    operation = Task { @MainActor in
      do {
        guard let old = XKeychain.load(), let refresh = old.refresh_token else {
          throw XFailure.setup
        }
        let next = try await tokenRequest([
          "refresh_token": refresh, "grant_type": "refresh_token", "client_id": clientID,
        ])
        try Task.checkCancellation()
        // X may rotate the refresh token. Persist it before a possibly failed lookup.
        let saved = XToken(
          access_token: next.access_token, refresh_token: next.refresh_token ?? refresh,
          expires_in: next.expires_in, token_type: next.token_type)
        try XKeychain.save(saved)
        let updated = try await lookup(saved)
        try Task.checkCancellation()
        save(updated)
        busy = false
      } catch { fail(error) }
    }
  }
  func disconnect(clientID: String) {
    guard !busy else { return }
    busy = true
    error = ""
    operation = Task { @MainActor in
      var revokeFailed = false
      if let token = XKeychain.load() {
        do {
          _ = try await request(
            url: "https://api.x.com/2/oauth2/revoke",
            fields: [
              "token": token.refresh_token ?? token.access_token, "client_id": clientID,
              "token_type_hint": token.refresh_token == nil ? "access_token" : "refresh_token",
            ])
        } catch { revokeFailed = true }
      }
      do {
        try XKeychain.clear()
        defaults.removeObject(forKey: profileKey)
        defaults.removeObject(forKey: "momentum.profile.nickname.v1")
        profile = nil
        error =
          revokeFailed
          ? xCopy(
            "Локальная связь удалена. При необходимости отзови доступ Momentum в настройках X.",
            "Local connection removed. Revoke Momentum in X settings if needed.") : ""
        busy = false
      } catch { fail(error) }
    }
  }
  private func save(_ p: XProfile) {
    if let encoded = try? JSONEncoder().encode(p) { defaults.set(encoded, forKey: profileKey) }
    profile = p
    defaults.removeObject(forKey: "momentum.profile.nickname.v1")
  }
  private func fail(_ e: Error) {
    busy = false
    error = e.localizedDescription
    operation = nil
  }
  private func tokenRequest(_ fields: [String: String]) async throws -> XToken {
    try JSONDecoder().decode(
      XToken.self, from: try await request(url: "https://api.x.com/2/oauth2/token", fields: fields))
  }
  private func lookup(_ token: XToken) async throws -> XProfile {
    try JSONDecoder().decode(
      XProfileEnvelope.self,
      from: try await request(url: "https://api.x.com/2/users/me", bearer: token.access_token)
    ).data
  }
  private func request(url: String, fields: [String: String]? = nil, bearer: String? = nil)
    async throws -> Data
  {
    guard MomentumXAPIMode.enabled else { throw XFailure.setup }
    guard let endpoint = URL(string: url) else { throw XFailure.setup }
    var req = URLRequest(
      url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
    if let fields {
      req.httpMethod = "POST"
      req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
      req.httpBody = MomentumXOAuth.form(fields)
    }
    if let bearer { req.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieAcceptPolicy = .never
    let session = URLSession(configuration: config)
    defer { session.finishTasksAndInvalidate() }
    let (data, response) = try await session.data(for: req)
    guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status)
    else { throw XFailure.server((response as? HTTPURLResponse)?.statusCode ?? 0) }
    return data
  }
}

struct MomentumXProfileCard: View {
  var body: some View {
    if MomentumXAPIMode.enabled {
      MomentumXVerifiedProfileCard()
    } else {
      MomentumXLocalProfileCard()
    }
  }
}
struct MomentumXLocalProfileCard: View {
  @AppStorage(MomentumXLocalProfile.storageKey) private var handle = ""
  @State private var editing = false
  @State private var draft = ""
  @State private var confirmRemove = false
  private var valid: String? { MomentumXLocalProfile.handle(draft) }
  private var saved: String? { MomentumXLocalProfile.handle(handle) }
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack(spacing: 15) {
        Text("𝕏").font(.system(size: 32, weight: .medium)).frame(width: 48, height: 48)
        VStack(alignment: .leading, spacing: 5) {
          Text(saved.map { "@" + $0 } ?? "X").font(.system(size: 17, weight: .semibold))
          Text(
            saved == nil
              ? xCopy("Подключение скоро", "Connection coming soon")
              : xCopy(
                "Ник сохранён локально · подключение скоро",
                "Handle saved locally · connection coming soon")
          ).font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        if let name = saved, let url = MomentumXLocalProfile.profileURL(name) {
          Link(destination: url) {
            Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .medium))
          }.buttonStyle(MomentumGlassStyle()).help(xCopy("Открыть профиль", "Open profile"))
          Button {
            draft = name
            editing = true
          } label: {
            Text(xCopy("Изменить", "Edit"))
          }.buttonStyle(MomentumGlassStyle())
          Button {
            confirmRemove = true
          } label: {
            Image(systemName: "xmark").font(.system(size: 12, weight: .medium))
          }.buttonStyle(MomentumGlassStyle()).help(xCopy("Убрать привязку", "Remove link"))
        } else {
          Button {
            draft = ""
            editing = true
          } label: {
            Label(xCopy("Указать ник", "Set handle"), systemImage: "link")
          }.buttonStyle(MomentumPrimaryStyle())
        }
      }
      Line()
      Text(
        xCopy(
          "Авторизация X пока недоступна. Ник для приветствия можно сохранить локально.",
          "X sign-in is unavailable for now. You can save a local handle for your greeting.")
      )
      .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }.padding(.vertical, 9)
      .momentumSheet(isPresented: $editing) {
        VStack(alignment: .leading, spacing: 18) {
          MomentumModalHeader(
            title: xCopy("Ник X", "X handle"),
            subtitle: xCopy(
              "Вставь ник или ссылку на свой профиль.", "Enter your handle or profile link."),
            close: { editing = false })
          HStack(spacing: 10) {
            Text("𝕏").font(.system(size: 22))
            TextField("@username", text: $draft).textFieldStyle(.roundedBorder)
          }
          if let valid {
            Label("@" + valid, systemImage: "checkmark.circle").font(.caption).foregroundStyle(
              accent)
          } else if !draft.isEmpty {
            Text(
              xCopy("Проверь ник или ссылку на профиль X.", "Check your X handle or profile link.")
            ).font(.caption).foregroundStyle(.secondary)
          }
          Text(
            xCopy(
              "Бесплатно, без авторизации и передачи данных в X.",
              "Free, without sign-in or sending data to X.")
          ).font(.caption).foregroundStyle(.secondary)
          HStack {
            Link(xCopy("Открыть X", "Open X"), destination: URL(string: "https://x.com/")!)
              .buttonStyle(.plain)
            Spacer()
            Button(xCopy("Сохранить", "Save")) {
              if let valid {
                handle = valid
                editing = false
              }
            }.buttonStyle(MomentumPrimaryStyle()).disabled(valid == nil)
          }
        }.padding(28).frame(width: 470)
      }
      .momentumConfirmation(
        xCopy("Убрать привязку X?", "Remove X link?"), isPresented: $confirmRemove,
        message: xCopy(
          "Ник исчезнет из приветствия.", "The handle will disappear from your greeting."),
        confirm: xCopy("Убрать", "Remove")
      ) { handle = "" }
  }
}
struct MomentumXVerifiedProfileCard: View {
  @StateObject private var account = XAccount()
  @State private var confirmDisconnect = false
  private var clientID: String { MomentumXOAuth.configuredClientID }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 15) {
        Text("𝕏").font(.system(size: 32, weight: .medium)).frame(width: 48, height: 48)
        VStack(alignment: .leading, spacing: 5) {
          Text(account.profile?.name ?? "X").font(.system(size: 16, weight: .semibold))
          Text(account.profile.map { "@" + $0.username } ?? xCopy("Не подключён", "Not connected"))
            .font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        if account.busy {
          ProgressView().controlSize(.small)
        } else if account.profile != nil {
          Button(xCopy("Обновить", "Refresh")) { account.refresh(clientID: clientID) }.buttonStyle(
            MomentumGlassStyle()
          ).disabled(clientID.isEmpty)
          Button(xCopy("Отключить", "Disconnect")) { confirmDisconnect = true }.buttonStyle(
            MomentumGlassStyle())
        } else {
          Button {
            account.connect(clientID: clientID)
          } label: {
            Label(xCopy("Подключить X", "Connect X"), systemImage: "arrow.up.right")
          }.buttonStyle(MomentumPrimaryStyle()).disabled(clientID.isEmpty)
        }
      }
      if account.busy {
        Button(xCopy("Отменить", "Cancel")) { account.cancel() }.buttonStyle(MomentumGlassStyle())
      }
      if !account.error.isEmpty {
        Text(account.error).font(.caption).foregroundStyle(.secondary).fixedSize(
          horizontal: false, vertical: true)
      }
      if clientID.isEmpty && account.profile == nil {
        Text(xCopy("Подключение пока недоступно.", "Connection is not available yet.")).font(
          .caption
        ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      } else {
        Text(
          xCopy(
            "Имя профиля используется в приветствии.", "Your profile name is used in the greeting.")
        )
        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.vertical, 9)
    .momentumConfirmation(
      xCopy("Отключить профиль X?", "Disconnect X profile?"), isPresented: $confirmDisconnect,
      message: xCopy(
        "Имя исчезнет из приветствия. Сохранённые данные авторизации будут удалены.",
        "Your greeting name and stored authorization will be removed."),
      confirm: xCopy("Отключить", "Disconnect")
    ) { account.disconnect(clientID: clientID) }
  }
}

struct MomentumXShareButton: View {
  var action: () -> Void
  var body: some View {
    Button(action: action) {
      Label(xCopy("Поделиться в X", "Share on X"), systemImage: "square.and.arrow.up")
    }
    .buttonStyle(MomentumGlassStyle())
  }
}
