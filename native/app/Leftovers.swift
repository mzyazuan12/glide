// macOS translates a speech model for the Neural Engine when it is first used, after every update
// too. That takes some twenty seconds. When Glide ends in the middle of it, 426 MB stay behind in
// its cache folder, and nobody ever removes them. So Glide does, when it starts.

import Foundation

enum Leftovers {
  static var folder: URL? {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent(Bundle.main.bundleIdentifier ?? "dev.glide.app").appendingPathComponent("com.apple.e5rt.e5bundlecache")
  }

  // "F908….tmp.54564_535083554880.bundle": the number of the process that was at it. Nil: nothing unfinished.
  static func maker(of name: String) -> pid_t? {
    guard name.hasSuffix(".bundle"), let from = name.range(of: ".tmp.") else { return nil }
    let number = name[from.upperBound...].prefix { $0.isNumber }
    return name[from.upperBound...].dropFirst(number.count).first == "_" ? pid_t(number) : nil
  }

  // What a process left that is no longer there. How many were removed.
  @discardableResult static func sweep(_ folder: URL?) -> Int {
    let files = FileManager.default
    guard let folder, let all = files.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return 0 }
    var gone = 0
    for case let one as URL in all {
      if all.level > 3 { all.skipDescendants(); continue }
      guard let pid = maker(of: one.lastPathComponent) else { continue }
      all.skipDescendants()
      if kill(pid, 0) == -1 && errno == ESRCH && (try? files.removeItem(at: one)) != nil { gone += 1 }
    }
    return gone
  }
}
