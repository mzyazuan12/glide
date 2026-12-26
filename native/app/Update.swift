// New versions. Glide asks GitHub for its newest release when it opens and every
// six hours. An older Glide shows that in its bubble and is used again after the
// update. A task that runs is never interrupted, and when GitHub cannot be reached
// or an update fails, the Glide that is there goes on working.
//
// Before the app is swapped, the download has to match the fingerprint GitHub gives
// for it, its signature has to be whole, and it has to be a newer Glide.

import AppKit
import ApplicationServices
import CryptoKit
import Security

final class Update {
  struct Release { let version: String, zip: URL, digest: String }
  static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
  static let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""

  private(set) var found: Release?
  private(set) var busy = false
  private var failed = false // then this version may be used on
  private var asked = Date.distantPast
  private var timer: Timer?
  private var checking: URLSessionDataTask?
  var onFound: () -> Void = {}

  var waits: Bool { found != nil && !failed }

  // Somebody who built Glide from its source updates it there.
  static var ready: Bool { testing != nil || FileManager.default.fileExists(atPath: Engine.folder + "/bin/node") }
  private static var feed: URL {
    if testing != nil, let own = ProcessInfo.processInfo.environment["GLIDE_FEED"], let url = URL(string: own) { return url }
    return URL(string: "https://api.github.com/repos/mzyazuan12/glide/releases/latest")!
  }

  func start() {
    guard Update.ready else { return }
    check()
    timer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in if let self, Date().timeIntervalSince(self.asked) > 6 * 3600 { self.check() } }
  }

  func stop() {
    timer?.invalidate()
    checking?.cancel()
    onFound = {}
  }

  // The answer: true for a newer Glide, false for none, nil when GitHub did not answer.
  func check(_ answer: @escaping (Bool?) -> Void = { _ in }) {
    guard !busy else { return }
    asked = Date()
    var request = URLRequest(url: Update.feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    request.setValue("Glide", forHTTPHeaderField: "User-Agent")
    checking?.cancel()
    checking = URLSession.shared.dataTask(with: request) { data, response, _ in
      let fine = testing != nil || (response as? HTTPURLResponse)?.statusCode == 200, newest = fine ? data.flatMap(Update.read) : nil
      DispatchQueue.main.async {
        guard let newest else { answer(nil); return }
        guard Update.newer(newest.version, than: Update.version) else { self.found = nil; answer(false); return }
        let news = self.found?.version != newest.version
        if news { self.failed = false }
        self.found = newest
        answer(true)
        if news { self.onFound() }
      }
    }
    checking?.resume()
  }

  static func newer(_ one: String, than other: String) -> Bool { one.compare(other, options: .numeric) == .orderedDescending }

  static func read(_ data: Data) -> Release? {
    guard let all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let tag = all["tag_name"] as? String,
      let file = (all["assets"] as? [[String: Any]])?.first(where: { $0["name"] as? String == "Glide.zip" }),
      let link = file["browser_download_url"] as? String, let zip = URL(string: link), testing != nil || (zip.scheme == "https" && zip.host == "github.com"),
      let digest = file["digest"] as? String, digest.hasPrefix("sha256:") else { return nil }
    return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, zip: zip, digest: String(digest.dropFirst(7)))
  }

  // Downloads it, checks it, puts it in this app's place and opens it again.
  func install(_ step: @escaping (String) -> Void, failed gone: @escaping (String) -> Void) {
    guard let release = found, !busy else { return }
    busy = true
    let app = Bundle.main.bundleURL
    let stop = { (why: String) in DispatchQueue.main.async { self.busy = false; self.failed = true; gone(why) } }
    guard !app.path.contains("/AppTranslocation/"), FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
      stop("Glide can't replace itself where it is. Move it to your Applications folder and open it again.")
      return
    }
    step("Downloading Glide \(release.version)")
    URLSession.shared.downloadTask(with: release.zip) { file, response, _ in
      let fine = testing != nil || (response as? HTTPURLResponse)?.statusCode == 200
      guard fine, let file else { stop("The new Glide could not be downloaded. You can go on with this one."); return }
      do {
        DispatchQueue.main.async { step("Checking it") }
        let files = FileManager.default, work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: work) }
        guard try Update.fingerprint(file) == release.digest.lowercased() else { stop("The download was damaged, so nothing was changed. You can go on with this Glide."); return }
        try Update.run("/usr/bin/ditto", ["-x", "-k", file.path, work.path])
        let new = work.appendingPathComponent("Glide.app")
        try Update.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", new.path])
        guard Update.sameMaker(app, new) else { stop("The download is not signed by Glide's maker, so nothing was changed."); return }
        let info = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier, Update.newer(info?["CFBundleShortVersionString"] as? String ?? "0", than: Update.version) else {
          stop("The download is not a newer Glide, so nothing was changed."); return
        }
        _ = try files.replaceItemAt(app, withItemAt: new)
        DispatchQueue.main.async { step("Opening Glide \(release.version)"); Update.reopen(app) }
      } catch { stop("The new Glide could not be put in place. You can go on with this one.") }
    }.resume()
  }

  // What macOS goes by to tell that two builds are the same app.
  private static func mark(_ app: URL) -> (code: SecStaticCode, rule: SecRequirement, words: String)? {
    var code: SecStaticCode?, rule: SecRequirement?, words: CFString?
    guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code, SecCodeCopyDesignatedRequirement(code, [], &rule) == errSecSuccess, let rule,
      SecRequirementCopyString(rule, [], &words) == errSecSuccess, let words else { return nil }
    return (code, rule, words as String)
  }
  static func signed(_ app: URL) -> Bool { mark(app)?.words.contains("certificate leaf") == true }
  // Once Glide has its certificate, only that certificate may replace it.
  static func sameMaker(_ old: URL, _ new: URL) -> Bool {
    guard signed(old) else { return true }
    guard let rule = mark(old)?.rule, let code = mark(new)?.code else { return false }
    return SecStaticCodeCheckValidity(code, [], rule) == errSecSuccess
  }

  // Before 0.10 every build was a new app to macOS. Its switches from then look on
  // but do nothing, so they are cleared one single time, and granted for good.
  static func firstSigned(_ then: @escaping (Bool) -> Void) {
    guard testing == nil, signed(Bundle.main.bundleURL), !Settings.defaults.bool(forKey: "signed"), let id = Bundle.main.bundleIdentifier else { then(false); return }
    Settings.defaults.set(true, forKey: "signed")
    guard Settings.welcomed, !AXIsProcessTrusted() else { then(false); return }
    DispatchQueue.global(qos: .userInitiated).async {
      for name in ["ScreenCapture", "Accessibility", "Microphone"] { try? run("/usr/bin/tccutil", ["reset", name, id]) }
      DispatchQueue.main.async { then(true) }
    }
  }

  private static func fingerprint(_ file: URL) throws -> String { SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined() }

  private static func run(_ tool: String, _ words: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = words
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw Problem("\(tool) failed.") }
  }

  private static func reopen(_ app: URL) {
    if testing != nil { FileHandle.standardError.write(Data("reopened\n".utf8)); return }
    let wait = Process()
    wait.executableURL = URL(fileURLWithPath: "/bin/sh")
    wait.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; exec /usr/bin/open \"$2\"", "glide", String(getpid()), app.path]
    do { try wait.run() } catch { return }
    NSApp.terminate(nil)
  }
}
