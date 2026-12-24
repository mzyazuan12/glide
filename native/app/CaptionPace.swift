// An answer as captions: a few lines at a time, no faster than somebody reads.
// Only numbers and words in here; Captions.swift draws them.

import CoreGraphics
import Foundation

struct CaptionPace {
  static let shown = 3               // lines at a time
  static let reading = 21.0          // characters a second, an easy pace
  static let rate = 40.0             // words a second that may appear, faster looks like a flash
  private(set) var lines: [[String]] = []
  private(set) var top = 0           // the first line that is still there
  private(set) var words = 0         // how many have appeared, from the beginning
  private var read = 0.0, due = 0.0, rested = 0.0
  var ended = false                  // the answer is complete

  private var counts: [Int] { lines.map(\.count) }
  var total: Int { counts.reduce(0, +) }
  // Everything has been read, and a moment more.
  var over: Bool { ended && rested >= 2.6 }

  // Lines only ever grow at the end, because words that arrive never change the ones before.
  mutating func set(_ lines: [[String]]) { self.lines = lines; words = min(words, total) }

  private func length(_ line: Int) -> Double { Double(lines[line].reduce(0) { $0 + $1.count + 1 }) }

  mutating func step(_ time: Double) {
    guard !lines.isEmpty else { return }
    // Words appear as long as they belong to the lines that fit.
    let room = lines.prefix(top + CaptionPace.shown).reduce(0) { $0 + $1.count }
    due = min(due + time * CaptionPace.rate, 6)
    while due >= 1 && words < room { words += 1; due -= 1 }
    // Somebody reads what is there.
    var seen = 0, there = 0.0
    for (index, line) in lines.enumerated() {
      let part = min(line.count, max(0, words - seen))
      if part > 0 { there += length(index) * Double(part) / Double(line.count) }
      seen += line.count
    }
    read = min(there, read + time * CaptionPace.reading)
    // The first line leaves when it has been read and the next words need its place.
    if total > room, words >= room, read >= (0...top).reduce(0) { $0 + length($1) } { top += 1 }
    rested = ended && words == total && read >= there - 0.5 ? rested + time : 0
  }

  // All of it at once: with reduced motion, and when somebody keeps it.
  mutating func finish() { words = total; top = max(0, lines.count - CaptionPace.shown) }

  // ── Words into lines ──

  // Fills one line after the other. `width` measures a text.
  static func lines(_ text: String, fit: CGFloat, width: (String) -> CGFloat) -> [[String]] {
    var out: [[String]] = []
    let space = width(" ")
    for paragraph in text.split(separator: "\n", omittingEmptySubsequences: true) {
      var line: [String] = [], wide: CGFloat = 0
      for word in paragraph.split(separator: " ").map(String.init) {
        let next = width(word)
        if !line.isEmpty && wide + space + next > fit { out.append(line); line = []; wide = 0 }
        wide += (line.isEmpty ? 0 : space) + next
        line.append(word)
      }
      if !line.isEmpty { out.append(line) }
    }
    return out
  }

  // A short answer that is there at once: lines of about the same length, no single word left over.
  static func balanced(_ text: String, fit: CGFloat, width: (String) -> CGFloat) -> [[String]] {
    let loose = lines(text, fit: fit, width: width)
    guard (2...shown).contains(loose.count) else { return loose }
    var low = fit / CGFloat(loose.count) * 0.8, high = fit
    for _ in 0..<12 { let middle = (low + high) / 2; if lines(text, fit: middle, width: width).count > loose.count { low = middle } else { high = middle } }
    return lines(text, fit: high, width: width)
  }

  // The marks of a written page mean nothing in a caption.
  static func plain(_ text: String) -> String {
    text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
      var line = line.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("```") { return "" }
      line = line.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
      line = line.replacingOccurrences(of: #"^[-*+]\s+"#, with: "• ", options: .regularExpression)
      line = line.replacingOccurrences(of: #"\[([^\]]+)\]\((?:[^)]+)\)"#, with: "$1", options: .regularExpression)
      return line.replacingOccurrences(of: #"\*\*|__|`"#, with: "", options: .regularExpression)
    }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
