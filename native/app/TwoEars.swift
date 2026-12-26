// One sentence, written down by two recognisers.
//
// The first is right more often. The second was told which names to expect: people, apps,
// what stands on the screen. Where the two differ and the second has one of those names,
// its words are taken; everywhere else the first one's.

import Foundation

enum TwoEars {
  static func together(_ first: String, _ second: String, _ names: [String]) -> String {
    let a = first.split(separator: " ").map(String.init), b = second.split(separator: " ").map(String.init), x = a.map(plain), y = b.map(plain)
    guard !a.isEmpty, !b.isEmpty, a.count < 120, b.count < 120 else { return first }
    let known = names.map { $0.split(separator: " ").map { plain(String($0)) }.filter { !$0.isEmpty } }.filter { !$0.isEmpty && ($0.count > 1 || $0[0].count > 2) }
    var out: [String] = []
    for part in spans(x, y) {
      let theirs = Array(y[part.b]), mine = Array(x[part.a])
      let named = !part.same && !theirs.isEmpty && theirs.count <= 5 && mine.count <= 5 && known.contains { name in
        let around = Array(x[max(0, part.a.lowerBound - name.count)..<min(x.count, part.a.upperBound + name.count)])
        return reaches(name, y, part.b) && !has(around, name)
      }
      if named {
        // The end of the sentence keeps the mark the first one gave it.
        var words = Array(b[part.b])
        if part.a.upperBound == a.count, let end = a.last?.last, ".?!".contains(end), let last = words.last { words[words.count - 1] = last.trimmingCharacters(in: CharacterSet(charactersIn: ".?!,")) + String(end) }
        out += words
      } else { out += a[part.a] }
    }
    return out.joined(separator: " ")
  }

  // Does one of these names lie in that stretch, or reach into it? "Claude" both have heard, "Code" only one.
  private static func reaches(_ name: [String], _ words: [String], _ part: Range<Int>) -> Bool {
    guard words.count >= name.count, !part.isEmpty else { return false }
    for from in 0...(words.count - name.count) where from < part.upperBound && from + name.count > part.lowerBound {
      if Array(words[from..<from + name.count]) == name { return true }
    }
    return false
  }
  private static func plain(_ word: String) -> String { word.lowercased().filter { $0.isLetter || $0.isNumber } }
  private static func has(_ words: [String], _ name: [String]) -> Bool {
    guard words.count >= name.count else { return false }
    return (0...(words.count - name.count)).contains { from in (0..<name.count).allSatisfy { words[from + $0] == name[$0] } }
  }

  // The stretches where both say the same, and those between them.
  private static func spans(_ a: [String], _ b: [String]) -> [(same: Bool, a: Range<Int>, b: Range<Int>)] {
    var long = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
    for i in stride(from: a.count - 1, through: 0, by: -1) { for j in stride(from: b.count - 1, through: 0, by: -1) { long[i][j] = a[i] == b[j] ? long[i + 1][j + 1] + 1 : max(long[i + 1][j], long[i][j + 1]) } }
    var out: [(same: Bool, a: Range<Int>, b: Range<Int>)] = [], i = 0, j = 0, fromA = 0, fromB = 0
    func close() { if fromA < i || fromB < j { out.append((false, fromA..<i, fromB..<j)) } }
    while i < a.count, j < b.count {
      if a[i] == b[j] { close(); out.append((true, i..<i + 1, j..<j + 1)); i += 1; j += 1; fromA = i; fromB = j } else if long[i + 1][j] >= long[i][j + 1] { i += 1 } else { j += 1 }
    }
    i = a.count
    j = b.count
    close()
    return out
  }
}

// While somebody talks, the quick ears are shown, unless they fall two words behind the others. On a busy
// Mac they can stand still for seconds: nothing was to be seen then, and after that everything at once.
struct Ahead {
  private var quick = "", shown = ""
  private(set) var other = ""
  private var behind = false
  private var ahead: Bool { Ahead.count(quick) >= Ahead.count(other) }
  private static func count(_ text: String) -> Int { text.split(separator: " ").count }
  // Whichever has heard more.
  var most: String { ahead ? quick : other }

  // The words to show now, or nil when nothing has changed.
  mutating func hear(_ text: String, first: Bool) -> String? {
    if first { quick = text } else { other = text }
    if ahead { behind = false } else if Ahead.count(other) > Ahead.count(quick) + 1 { behind = true } // by one word: as it was, so nothing jumps to and fro
    let best = behind ? other : quick
    guard best != shown, !best.isEmpty else { return nil }
    shown = best
    return best
  }
}

// The end of a sentence, for whoever cannot wait for it as long as it takes.
final class Ending {
  private let lock = NSLock()
  private var words: String?
  init(_ end: @escaping () async -> String) {
    Task { let text = await end(); self.lock.withLock { self.words = text } }
  }
  func words(within seconds: Double) async -> String? {
    let until = Date().addingTimeInterval(seconds)
    while true {
      if let words = lock.withLock({ words }) { return words }
      if Date() >= until { return nil }
      try? await Task.sleep(nanoseconds: 8_000_000)
    }
  }
}
