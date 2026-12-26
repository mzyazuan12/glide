// The words Glide knows because of you: names you added, names you corrected,
// and what a name sounds like to the recogniser. It all stays in one file on
// this Mac, ~/.glide/words.json, that you can read and edit.
//
// Before a sentence is used, `fix` puts the right names into it:
//   1. "when I say X, write Y"
//   2. a mishearing you corrected before
//   3. words that sound like a name you use, an app you have or a name on screen
// An ordinary word is never exchanged only because it sounds like a name.

import AppKit

struct Word: Codable, Equatable {
  var text: String
  var heard: [String: Int] = [:] // what the recogniser made of it, and how often you corrected that
  var added = Date()
  var used: Date?
  var learned = false            // from a correction; false: you added it yourself
}

struct Swap: Codable, Equatable { var say: String, write: String }

struct Name {
  enum Kind { case yours, app, screen }
  let text: String, kind: Kind
}

final class Words {
  static let shared = Words()
  private struct Kept: Codable { var words: [Word] = []; var swaps: [Swap] = []; var never: [String] = [] }
  private var kept = Kept() { didSet { save() } }
  private let file: URL
  var onChange: () -> Void = {}

  init(file: URL? = nil) {
    let home = ProcessInfo.processInfo.environment["GLIDE_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".glide")
    self.file = file ?? home.appendingPathComponent("words.json")
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    if let data = try? Data(contentsOf: self.file), let old = try? decoder.decode(Kept.self, from: data) { kept = old }
  }

  private func save() {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? encoder.encode(kept).write(to: file, options: .atomic)
    onChange()
  }

  // ── What is known ──

  // Your own first, then the ones used last.
  var words: [Word] { kept.words.sorted { ($0.learned ? 1 : 0, $1.used ?? $1.added) < ($1.learned ? 1 : 0, $0.used ?? $0.added) } }
  var swaps: [Swap] { kept.swaps }

  @discardableResult func add(_ text: String, heard: String? = nil, learned: Bool = false) -> Bool {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard text.count > 1, text.count < 60 else { return false }
    if learned && kept.never.contains(plain(text)) { return false }
    if !learned { kept.never.removeAll { $0 == plain(text) } }
    var word = kept.words.first { plain($0.text) == plain(text) } ?? Word(text: text, learned: learned)
    word.text = text
    if !learned { word.learned = false }
    if let heard, plain(heard) != plain(text) { word.heard[heard.lowercased(), default: 0] += 1 }
    kept.words = kept.words.filter { plain($0.text) != plain(text) } + [word]
    return true
  }

  // Taken out by hand: it is not learned again by itself.
  func remove(_ text: String) {
    kept.words.removeAll { plain($0.text) == plain(text) }
    if !kept.never.contains(plain(text)) { kept.never.append(plain(text)) }
  }

  func swap(say: String, write: String) {
    let say = say.trimmingCharacters(in: .whitespacesAndNewlines), write = write.trimmingCharacters(in: .whitespacesAndNewlines)
    kept.swaps.removeAll { plain($0.say) == plain(say) }
    if !say.isEmpty && !write.isEmpty { kept.swaps.append(Swap(say: say, write: write)) }
  }

  private static let sites = ["GitHub", "GitHub.com", "YouTube", "Gmail", "LinkedIn", "Reddit", "Wikipedia", "Google Docs", "Google Drive", "Google Calendar", "ChatGPT", "Instagram", "WhatsApp", "Netflix", "Amazon", "Notion", "Figma"]
  // For the recogniser: what somebody is likely to say, most likely first.
  func hints(_ names: [Name]) -> [String] {
    let yours = words.map(\.text) + swaps.map(\.say)
    // Nobody says "Google Chrome": the short name helps more than the long one.
    let short = names.compactMap { name in ["Google ", "Microsoft ", "Adobe ", "Apple "].first(where: name.text.hasPrefix).map { String(name.text.dropFirst($0.count)) } }
    return Array(NSOrderedSet(array: yours + short + Words.sites + names.map(\.text)).array.compactMap { $0 as? String }.prefix(200))
  }

  // ── Putting the right names in ──

  private struct Piece { let word: String, range: Range<String.Index> }

  private func pieces(_ text: String) -> [Piece] {
    var out: [Piece] = [], start: String.Index?
    for index in text.indices {
      let letter = text[index].isLetter || text[index].isNumber || (start != nil && (text[index] == "'" || text[index] == "’"))
      if letter { if start == nil { start = index } } else if let from = start { out.append(Piece(word: String(text[from..<index]), range: from..<index)); start = nil }
    }
    if let from = start { out.append(Piece(word: String(text[from...]), range: from..<text.endIndex)) }
    return out
  }

  private static let opens: Set<String> = ["open", "launch", "start", "quit", "to", "in", "into", "close"]
  private static let small: Set<String> = ["the", "a", "an", "of", "and"]

  func fix(_ text: String, names: [Name] = []) -> String {
    var text = text
    for swap in kept.swaps.sorted(by: { $0.say.count > $1.say.count }) { text = exchange(plain(swap.say), swap.write, in: text) }
    var used: Set<String> = []
    // Corrected before. One ordinary word needs a second correction, so that
    // "enter" does not turn into the font Inter everywhere.
    for word in kept.words {
      for (heard, times) in word.heard.sorted(by: { $0.key.count > $1.key.count }) {
        let parts = pieces(heard).map(\.word)
        guard !parts.isEmpty, times > 1 || parts.count > 1 || !Words.ordinary(parts[0]) else { continue }
        let now = exchange(plain(heard), word.text, in: text)
        if now != text { text = now; used.insert(word.text) }
      }
    }
    text = bySound(text, kept.words.map { Name(text: $0.text, kind: .yours) } + names, &used)
    if !used.isEmpty { kept.words = kept.words.map { word in var word = word; if used.contains(word.text) { word.used = Date() }; return word } }
    return text
  }

  // Every place where these words stand by themselves.
  private func exchange(_ say: String, _ write: String, in text: String) -> String {
    let wanted = say.split(separator: " ").map(String.init), all = pieces(text)
    guard !wanted.isEmpty, all.count >= wanted.count else { return text }
    var out = "", from = text.startIndex, index = 0
    while index <= all.count - wanted.count {
      if (0..<wanted.count).allSatisfy({ plain(all[index + $0].word) == wanted[$0] }) {
        out += text[from..<all[index].range.lowerBound] + write
        from = all[index + wanted.count - 1].range.upperBound
        index += wanted.count
      } else { index += 1 }
    }
    return out + text[from...]
  }

  private func bySound(_ text: String, _ names: [Name], _ used: inout Set<String>) -> String {
    struct Known { let name: Name, joined: String, sound: [Sound], weight: Double, count: Int, ordinary: Bool }
    var seen: Set<String> = []
    let known = names.compactMap { name -> Known? in
      let joined = plain(name.text).replacingOccurrences(of: " ", with: ""), parts = pieces(name.text).map(\.word)
      guard joined.count >= 4, parts.count <= 3, seen.insert(joined).inserted, joined.contains(where: \.isLetter) else { return nil }
      let sound = Sound.of(parts.joined())
      return Known(name: name, joined: joined, sound: sound, weight: sound.reduce(0) { $0 + $1.weight }, count: parts.count, ordinary: parts.allSatisfy(Words.ordinary))
    }
    let all = pieces(text), exact = Set(known.map(\.joined))
    var out = "", from = text.startIndex, index = 0
    while index < all.count {
      var best: (known: Known, count: Int, score: Double)?
      let before = index > 0 ? all[index - 1].word.lowercased() : ""
      for count in 1...3 where index + count <= all.count {
        let words = all[index..<index + count].map(\.word), joined = plain(words.joined())
        // Only a space may stand between words that belong together.
        if count > 1 && zip(all[index..<index + count - 1], all[index + 1..<index + count]).contains(where: { text[$0.range.upperBound..<$1.range.lowerBound] != " " }) { break }
        if Words.small.contains(words[0].lowercased()) || (count > 1 && Words.small.contains(words[count - 1].lowercased())) { continue }
        let common = words.allSatisfy(Words.ordinary), usual = common && !(index > 0 && words.contains { $0.first!.isUppercase })
        let sureOf = count == 1 && (joined.count < 4 || words[0].dropFirst().contains(where: \.isUppercase)) // macOS, API: written with care already
        let sound = Sound.of(words.joined()), short = count > 1 ? Sound.of(words.filter { !Words.small.contains($0.lowercased()) }.joined()) : sound
        for one in known {
          let same = one.joined == joined
          if same {
            // Only its writing: "claude code" is Claude Code, "notes" may just be notes.
            if one.ordinary && one.name.kind != .yours && !(one.name.kind == .app && Words.opens.contains(before)) { continue }
            if best == nil || best!.score < 2 || count > best!.count { best = (one, count, 2) }
            continue
          }
          // The name itself is in there: nothing to put right.
          if exact.contains(joined) || (count > 1 && (words.contains { exact.contains(plain($0)) } || (count == 3 && [words[0] + words[1], words[1] + words[2]].contains { exact.contains(plain($0)) }))) { continue }
          let yours = one.name.kind == .yours, opening = one.name.kind == .app && ["open", "launch", "quit"].contains(before)
          var need = opening ? 0.7 : yours ? 0.76 : 0.86
          if !opening {
            if sureOf || (one.ordinary && !yours) || (usual && count == 1) { continue }
            // Several everyday words in a row are rarely one name: only a long name that fits very well.
            if common { if count > 1 && (!yours || one.weight < (one.ordinary ? 4 : 3)) { continue }; need = max(need, 0.84) }
          }
          if count > one.count + 1 { need += 0.04 }
          // A name of yours goes before an app that sounds much the same. A
          // longer stretch has to fit clearly better than a shorter one.
          let score = max(Sound.alike(sound, one.sound), Sound.alike(short, one.sound))
          guard score >= need else { continue }
          if count > 1 && Sound.alike(Sound.of(words.dropFirst().joined()), one.sound) >= score { continue } // it starts a word later
          let value = score + (one.name.kind == .yours ? 0.08 : 0) - Double(count) * 0.02
          if value > (best?.score ?? 0) { best = (one, count, value) }
        }
      }
      guard let best else { index += 1; continue }
      let last = all[index + best.count - 1]
      out += text[from..<all[index].range.lowerBound] + best.known.name.text
      // "Priya's" keeps its ending.
      if let end = last.word.range(of: "['’]s$", options: .regularExpression), !best.known.joined.hasSuffix("s") || plain(last.word) != best.known.joined { out += last.word[end] }
      from = last.range.upperBound
      if best.known.name.kind == .yours { used.insert(best.known.name.text) }
      index += best.count
    }
    return out + text[from...]
  }

  // ── Learning ──

  // Somebody changed what was heard. A word is learned when exactly that word
  // was exchanged, the new one sounds like the old one, and it is a name or a
  // term and not everyday language. Returns what was learned.
  func learn(heard: String, corrected: String) -> [String] {
    var learned: [String] = []
    for (old, new) in changes(pieces(heard).map(\.word), pieces(corrected).map(\.word)) {
      guard (1...3).contains(old.count), (1...3).contains(new.count) else { continue }
      let was = old.joined(separator: " "), now = new.joined(separator: " ")
      guard plain(was) != plain(now), now.filter(\.isLetter).count > 2 else { continue }
      guard !new.allSatisfy({ Words.ordinary($0) && !$0.dropFirst().contains(where: \.isUppercase) && $0.first?.isUppercase != true }) else { continue }
      guard Sound.alike(Sound.of(old.joined()), Sound.of(new.joined())) >= 0.42 else { continue }
      if add(now, heard: was, learned: !kept.words.contains { plain($0.text) == plain(now) && !$0.learned }) { learned.append(now) }
    }
    return learned.count <= 4 ? learned : []
  }

  // "No, I said Figma", "not Sigma, Figma", "I meant Priya".
  func learn(from answer: String, after heard: String) -> [String] {
    let patterns = ["^(?:no|nope|sorry|wait)?[,. ]*(?:i|we) (?:said|meant|mean|was saying)[: ,]+(.+)$", "^(?:no|nope)?[,. ]*not .+?[,;] *(?:but )?(.+)$", "^(?:no|nope)[,. ]+(?:it'?s|its|it is) (?:called |spelled |written )?(.+)$"]
    for pattern in patterns {
      guard let found = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive).firstMatch(in: answer, range: NSRange(answer.startIndex..., in: answer)), let range = Range(found.range(at: 1), in: answer) else { continue }
      let new = pieces(String(answer[range])).map(\.word), old = pieces(heard).map(\.word)
      guard (1...3).contains(new.count) else { return [] }
      var best: (String, Double)?
      for count in 1...3 { for index in 0..<max(0, old.count - count + 1) {
        let words = old[index..<index + count], score = Sound.alike(Sound.of(words.joined()), Sound.of(new.joined()))
        if score >= 0.6 && score > (best?.1 ?? 0) && plain(words.joined()) != plain(new.joined()) { best = (words.joined(separator: " "), score) }
      } }
      return best.map { learn(heard: $0.0, corrected: new.joined(separator: " ")) } ?? []
    }
    return []
  }

  // The runs of words that were exchanged. Words only added or only taken out
  // are not corrections.
  private func changes(_ old: [String], _ new: [String]) -> [([String], [String])] {
    guard old.count < 200, new.count < 200 else { return [] }
    let a = old.map(plain), b = new.map(plain)
    var long = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
    for i in stride(from: a.count - 1, through: 0, by: -1) { for j in stride(from: b.count - 1, through: 0, by: -1) { long[i][j] = a[i] == b[j] ? long[i + 1][j + 1] + 1 : max(long[i + 1][j], long[i][j + 1]) } }
    guard long[0][0] > 0 || (old.count <= 3 && new.count <= 3) else { return [] } // everything is different: a new sentence
    var out: [([String], [String])] = [], i = 0, j = 0, was: [String] = [], now: [String] = []
    while i < a.count || j < b.count {
      if i < a.count && j < b.count && a[i] == b[j] {
        if !was.isEmpty && !now.isEmpty { out.append((was, now)) }
        was = []; now = []; i += 1; j += 1
      } else if j < b.count && (i == a.count || long[i][j + 1] >= long[i + 1][j]) { now.append(new[j]); j += 1 } else { was.append(old[i]); i += 1 }
    }
    if !was.isEmpty && !now.isEmpty { out.append((was, now)) }
    return out.count <= 3 ? out : []
  }

  // Undo: gone, and not learned again by itself.
  func undo(_ learned: [String]) { learned.forEach(remove) }

  // ── Everyday words ──

  private static var known: [String: Bool] = [:]
  static func ordinary(_ word: String) -> Bool {
    let word = word.lowercased()
    if word.allSatisfy(\.isNumber) { return true }
    if let answer = known[word] { return answer }
    let checker = NSSpellChecker.shared
    let answer = checker.checkSpelling(of: word, startingAt: 0, language: checker.language(), wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
    known[word] = answer
    return answer
  }
}

// Lower case, no accents, no signs, one space between words.
func plain(_ text: String) -> String {
  text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).replacingOccurrences(of: "['’]", with: "", options: .regularExpression)
    .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
}

// Roughly how a word sounds in English: consonants count, vowels hardly do.
enum Sound: Equatable {
  case vowel
  case letter(Character) // b d f g h j k l m n p r s t v w, X for sh and ch, T for th

  private static var kept: [String: [Sound]] = [:]
  static func of(_ word: String) -> [Sound] {
    if let known = kept[word] { return known }
    if kept.count > 4000 { kept = [:] }
    let sounds = spell(word)
    kept[word] = sounds
    return sounds
  }

  private static func spell(_ word: String) -> [Sound] {
    let letters = Array(plain(word).replacingOccurrences(of: " ", with: ""))
    var out: [Sound] = [], index = 0
    func at(_ offset: Int) -> Character? { index + offset >= 0 && index + offset < letters.count ? letters[index + offset] : nil }
    func add(_ sound: Sound) { if out.last != sound { out.append(sound) } }
    while index < letters.count {
      let letter = letters[index], next = at(1)
      var step = 1
      switch letter {
      case "a", "e", "i", "o", "u": add(.vowel)
      case "y": add(index == 0 && next != nil && "aeiou".contains(next!) ? .letter("j") : .vowel)
      case "c":
        if next == "h" { add(.letter(index > 0 && at(-1) == "s" ? "k" : "X")); step = 2 } else if next == "k" { add(.letter("k")); step = 2 } else if let next, "eiy".contains(next) { add(.letter("s")) } else { add(.letter("k")) }
      case "s": if next == "h" { add(.letter("X")); step = 2 } else { add(.letter("s")) }
      case "t":
        if next == "h" { add(.letter("T")); step = 2 } else if next == "i", at(2) == "o" { add(.letter("X")) } else if next == "c", at(2) == "h" { add(.letter("X")); step = 3 } else { add(.letter("t")) }
      case "g":
        if next == "h" { if index == 0 { add(.letter("g")) }; step = 2 } else if let next, "ey".contains(next), index > 0 { add(.letter("j")) } else { add(.letter("g")) }
      case "p": if next == "h" { add(.letter("f")); step = 2 } else { add(.letter("p")) }
      case "k": if next == "n" && index == 0 { step = 1 } else { add(.letter("k")) }
      case "w": if next == "r" && index == 0 { step = 1 } else { add(.letter("w")); if next == "h" { step = 2 } }
      case "h": if index == 0 || !"aeiou".contains(letters[index - 1]) || (next.map { "aeiou".contains($0) } ?? false) { add(.letter("h")) }
      case "q": add(.letter("k")); if next == "u" { add(.letter("w")); step = 2 }
      case "x": if index > 0 { add(.letter("k")) }; add(.letter("s"))
      case "z": add(.letter("s"))
      case "j": add(.letter("j"))
      default: add(letter.isLetter ? .letter(letter) : .letter(letter))
      }
      index += step
    }
    return out
  }

  var weight: Double {
    switch self {
    case .vowel: return 0.25
    case .letter("h"): return 0.35
    case .letter("r"), .letter("l"), .letter("n"), .letter("w"), .letter("j"): return 0.7
    default: return 1
    }
  }

  private static let near: [Set<Character>] = [["b", "p"], ["d", "t"], ["g", "k"], ["f", "v"], ["s", "X"], ["m", "n"], ["l", "r"], ["T", "t"], ["T", "d"], ["T", "s"], ["T", "f"], ["j", "X"], ["w", "v"], ["b", "v"], ["j", "g"]]
  private static let hard: Set<Character> = ["b", "d", "g", "p", "t", "k", "h"]

  private func change(_ other: Sound) -> Double {
    if self == other { return 0 }
    guard case .letter(let a) = self, case .letter(let b) = other else { return weight + other.weight }
    if Sound.near.contains([a, b]) { return 0.35 }
    if Sound.hard.contains(a) && Sound.hard.contains(b) { return 0.7 }
    return 1
  }

  // 1: the same sounds. 0: nothing in common.
  static func alike(_ a: [Sound], _ b: [Sound]) -> Double {
    guard !a.isEmpty, !b.isEmpty else { return 0 }
    let whole = max(a.reduce(0) { $0 + $1.weight }, b.reduce(0) { $0 + $1.weight })
    if abs(a.reduce(0) { $0 + $1.weight } - b.reduce(0) { $0 + $1.weight }) > whole * 0.5 { return 0 }
    var row = b.reduce(into: [0.0]) { $0.append($0.last! + $1.weight) }
    for one in a {
      var next = [row[0] + one.weight]
      for (index, other) in b.enumerated() { next.append(min(row[index + 1] + one.weight, next[index] + other.weight, row[index] + one.change(other))) }
      row = next
    }
    return max(0, 1 - row.last! / whole)
  }
}
