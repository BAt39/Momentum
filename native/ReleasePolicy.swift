import Foundation

/// The public website and repository are deliberately fixed, not supplied by an API response.
enum MomentumPublicLinks {
  static let website = URL(string: "https://bat39.github.io/momentum-website/")!
  static let releases = URL(string: "https://api.github.com/repos/BAt39/Momentum/releases?per_page=30")!

  static func support(amountCents: Int) -> URL? {
    guard (100...1_000_000).contains(amountCents) else { return nil }
    var parts = URLComponents(url: website, resolvingAgainstBaseURL: false)!
    let amount = "\(amountCents / 100).\(String(format: "%02d", amountCents % 100))"
    parts.queryItems = [URLQueryItem(name: "supportAmount", value: amount)]
    parts.fragment = "support"
    return parts.url
  }

  /// Parse ASCII currency without floating-point, grouping, exponents, or locale ambiguity.
  static func supportCents(_ input: String) -> Int? {
    let value = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
    guard value.range(of: #"^[0-9]{1,5}(?:\.[0-9]{1,2})?\z"#, options: .regularExpression) != nil else { return nil }
    let items = value.split(separator: ".")
    guard let dollars = Int(items[0]) else { return nil }
    let fraction = items.count == 2 ? String(items[1]) : ""
    let cents = dollars * 100 + (Int(fraction + (fraction.count == 1 ? "0" : "")) ?? 0)
    return (100...1_000_000).contains(cents) ? cents : nil
  }
}

/// The release channel currently accepts stable and numbered beta releases only.
struct MomentumReleaseVersion: Comparable {
  let major: Int
  let minor: Int
  let patch: Int
  let beta: Int?

  init?(_ raw: String) {
    let value = raw.hasPrefix("v") ? String(raw.dropFirst()) : raw
    guard value.count <= 40,
      value.range(of: #"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-beta\.([1-9][0-9]*))?\z"#, options: .regularExpression) != nil else { return nil }
    let suffix = value.components(separatedBy: "-beta.")
    let numbers = suffix[0].split(separator: ".").compactMap { Int($0) }
    guard numbers.count == 3 else { return nil }
    major = numbers[0]; minor = numbers[1]; patch = numbers[2]
    if suffix.count == 2 {
      guard let number = Int(suffix[1]) else { return nil }
      beta = number
    } else { beta = nil }
  }

  var base: String { "\(major).\(minor).\(patch)" }
  var label: String { beta.map { "\(base)-beta.\($0)" } ?? base }

  static func < (lhs: Self, rhs: Self) -> Bool {
    if lhs.major != rhs.major { return lhs.major < rhs.major }
    if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
    if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
    switch (lhs.beta, rhs.beta) {
    case (let left?, let right?): return left < right
    case (_?, nil): return true
    default: return false
    }
  }

  static func installed(short: String?, tag: String?) -> Self? {
    guard let short, let baseVersion = Self(short) else { return nil }
    if let tag, let tagged = Self(tag), tagged.base == baseVersion.base { return tagged }
    // Existing public app builds predate MomentumReleaseTag; their documented tag is beta.1.
    return Self(baseVersion.label + (baseVersion.beta == nil ? "-beta.1" : ""))
  }
}

struct MomentumGitHubRelease: Decodable {
  struct Asset: Decodable {
    let name: String
    let state: String
    let size: Int
    let browser_download_url: String
  }
  let tag_name: String
  let draft: Bool
  let prerelease: Bool
  let assets: [Asset]

  var version: MomentumReleaseVersion? { MomentumReleaseVersion(tag_name) }

  var compatible: Bool {
    guard !draft, let version, prerelease == (version.beta != nil) else { return false }
    let expectedName = "Momentum-\(version.base)-macOS-arm64.dmg"
    return assets.contains { asset in
      guard (1...2_000_000_000).contains(asset.size), asset.state == "uploaded", asset.name == expectedName,
        let components = URLComponents(string: asset.browser_download_url),
        components.scheme == "https", components.host?.lowercased() == "github.com", components.port == nil,
        components.user == nil, components.password == nil, components.query == nil, components.fragment == nil else { return false }
      return components.path == "/BAt39/Momentum/releases/download/\(tag_name)/\(expectedName)"
    }
  }

  static func latest(in data: Data, compatiblePlatform: Bool) throws -> MomentumReleaseVersion? {
    guard compatiblePlatform else { return nil }
    let results = try JSONDecoder().decode([Self].self, from: data)
    return results.filter(\.compatible).compactMap(\.version).max()
  }
}
