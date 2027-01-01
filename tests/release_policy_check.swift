import Foundation

@main struct ReleasePolicyCheck {
  static func main() throws {
    func version(_ raw: String) -> MomentumReleaseVersion { MomentumReleaseVersion(raw)! }
    precondition(version("v0.9.53-beta.2") > version("0.9.53-beta.1"))
    precondition(version("0.9.53") > version("0.9.53-beta.999"))
    precondition(version("0.10.0-beta.1") > version("0.9.999"))
    precondition(version("0.9.54-beta.1") > version("0.9.53"))
    for value in ["0.9", "0.9.54-beta.0", "0.9.54-rc.1", "0.9.054", "0.9.54-beta.1\n", "0.9.54-beta.1+metadata", "0.9.999999999999999999999999999999999999999999999999"] {
      precondition(MomentumReleaseVersion(value) == nil, value)
    }
    precondition(MomentumReleaseVersion.installed(short:"0.9.53", tag:nil)?.label == "0.9.53-beta.1")
    precondition(MomentumReleaseVersion.installed(short:"0.9.53", tag:"v0.9.53-beta.2")?.label == "0.9.53-beta.2")
    precondition(MomentumReleaseVersion.installed(short:"0.9.54", tag:"v0.9.53-beta.2")?.label == "0.9.54-beta.1")
    func release(_ tag: String, draft: Bool = false, beta: Bool = true, asset: String? = nil, host: String = "github.com", state: String = "uploaded", size: Int = 100) -> [String:Any] {
      let base = version(tag).base
      let name = asset ?? "Momentum-\(base)-macOS-arm64.dmg"
      return ["tag_name":tag,"draft":draft,"prerelease":beta,"assets":[["name":name,"state":state,"size":size,
        "browser_download_url":"https://\(host)/BAt39/Momentum/releases/download/\(tag)/\(name)"]]]
    }
    let records = [release("v0.9.53-beta.1"), release("v0.9.54-beta.2"), release("v99.0.0-beta.1",draft:true), release("v9.0.0-beta.1",asset:"Momentum-9.0.0-Windows.exe"), release("v9.1.0-beta.1", host:"example.com"), release("v9.2.0-beta.1", state:"open"), release("v9.3.0-beta.1",size:0)]
    let data = try JSONSerialization.data(withJSONObject: records)
    precondition(try! MomentumGitHubRelease.latest(in:data,compatiblePlatform:true) == version("0.9.54-beta.2"))
    precondition(try! MomentumGitHubRelease.latest(in:data,compatiblePlatform:false) == nil)
    let stable = try JSONSerialization.data(withJSONObject: records + [release("v0.9.54", beta:false)])
    precondition(try! MomentumGitHubRelease.latest(in:stable,compatiblePlatform:true) == version("0.9.54"))
    for (input,cents) in [("1",100),("5",500),("10",1000),("12.50",1250),("12,5",1250),("10000.00",1000000)] {
      precondition(MomentumPublicLinks.supportCents(input) == cents)
      let url = MomentumPublicLinks.support(amountCents:cents)!
      let parts = URLComponents(url:url,resolvingAgainstBaseURL:false)!
      precondition(parts.host == "bat39.github.io" && parts.path == "/momentum-website/" && parts.fragment == "support")
      precondition(parts.queryItems?.count == 1 && parts.queryItems?.first?.name == "supportAmount")
    }
    for input in ["", "0.99", "10000.01", "1.000", "1e4", "1&token=secret", "-5", "١٢", "Infinity", ".5", "https://bad.example"] {
      precondition(MomentumPublicLinks.supportCents(input) == nil, input)
    }
    precondition(MomentumPublicLinks.support(amountCents:99) == nil)
    precondition(MomentumPublicLinks.support(amountCents:1_000_001) == nil)
    print("Release semver, compatible published assets, official links and support amount validation PASS")
  }
}
