// Which keys call Glide. This file knows what a press means and which shortcut
// is the best one here; Shortcut.swift listens to the keyboard and asks macOS.

import Foundation

// Tells a tap of one key from holding it, and both from ordinary use of the key:
// Option for an é, Control for a shortcut, a click with Command.
struct TapReader {
  enum Event { case down, up, other } // the key itself; anything else on the keyboard or the mouse
  enum Act: Equatable { case tap, holdBegan, holdEnded, holdCancelled }
  static let limit = 0.24, pause = 0.36 // seconds
  private enum State: Equatable { case idle, down(Double), held, spoiled, once(Double) }

  let taps: Int // 1, or 2 for a double tap
  private var state = State.idle, count = 0
  init(taps: Int = 1) { self.taps = taps }

  // When `tick` wants to be called: a key that is still down then is held.
  var deadline: Double? { if case .down(let since) = state, count == taps { return since + TapReader.limit }; return nil }

  mutating func take(_ event: Event, at now: Double) -> Act? {
    switch (event, state) {
    case (.down, .once(let last)) where now - last <= TapReader.pause: count += 1; state = .down(now)
    case (.down, .idle), (.down, .once): count = 1; state = .down(now)
    case (.up, .down(let since)):
      guard now - since <= TapReader.limit else { state = .idle; count = 0; return nil }
      if count >= taps { state = .idle; count = 0; return .tap }
      state = .once(now)
    case (.up, .held): state = .idle; count = 0; return .holdEnded
    case (.up, _): state = .idle; count = 0
    case (.other, .down): state = .spoiled
    case (.other, .held): state = .spoiled; return .holdCancelled
    case (.other, .once): state = .idle; count = 0
    default: break
    }
    return nil
  }

  mutating func tick(at now: Double) -> Act? {
    guard let deadline, now >= deadline - 0.001 else { return nil }
    state = .held
    return .holdBegan
  }

  mutating func forget() { state = .idle; count = 0 }
}

// One way to call Glide.
struct Chord: Equatable, Codable {
  enum Kind: String, Codable { case modifier, combination }
  var kind: Kind
  var key: Int                 // the virtual key code
  var modifiers = 0            // of a combination, as Carbon counts them
  var taps = 1
  var caps: [String]           // what is printed on the keys: ["⌃", "Space"]

  static let command = 256, shift = 512, option = 2048, control = 4096 // Carbon's numbers
  static let rightOption = Chord(kind: .modifier, key: 61, caps: ["right ⌥"])
  static let rightCommand = Chord(kind: .modifier, key: 54, caps: ["right ⌘"])
  static let globe = Chord(kind: .modifier, key: 63, caps: ["fn"])
  static let doubleControl = Chord(kind: .modifier, key: 59, taps: 2, caps: ["⌃", "⌃"])
  static let controlSpace = Chord(kind: .combination, key: 49, modifiers: control, caps: ["⌃", "Space"])
  static let optionSpace = Chord(kind: .combination, key: 49, modifiers: option, caps: ["⌥", "Space"])
  // Works before macOS lets Glide see single keys, and while a password field hides them.
  static let spare = Chord(kind: .combination, key: 5, modifiers: control | option, caps: ["⌃", "⌥", "G"])
  static let offered = [rightOption, rightCommand, globe, doubleControl, controlSpace, optionSpace]

  // The bits of `CGEventFlags` that say this very key is down, left and right apart.
  var mask: UInt64 { [58: 0x20, 61: 0x40, 55: 0x08, 54: 0x10, 59: 0x01, 62: 0x2000, 56: 0x02, 60: 0x04, 63: 0x800000][key] ?? 0 }
  static let anyModifier: UInt64 = 0x20 | 0x40 | 0x08 | 0x10 | 0x01 | 0x2000 | 0x02 | 0x04

  var name: String {
    switch self {
    case .rightOption: return "Right Option"
    case .rightCommand: return "Right Command"
    case .globe: return "Globe (fn)"
    case .doubleControl: return "Control twice"
    default: return kind == .modifier ? caps.joined(separator: " ") : caps.map { ["⌃": "Control", "⌥": "Option", "⇧": "Shift", "⌘": "Command"][$0] ?? $0 }.joined(separator: "+")
    }
  }
  var action: String { kind == .modifier ? "Tap \(name)" : "Press \(name)" }
  var hold: String { taps == 2 ? "Tap, then hold" : "Hold" }
}

// What other apps use, as far as it is known, and which shortcut is left for Glide.
enum Shortcuts {
  struct App { let id: String, name: String, takes: [Chord], why: String }
  // Only the shortcuts these apps come with. Somebody may have changed them.
  static let known = [
    App(id: "com.openai.chat", name: "ChatGPT", takes: [.optionSpace], why: "ChatGPT opens with Option+Space"),
    App(id: "com.openai.codex", name: "ChatGPT", takes: [.optionSpace], why: "ChatGPT opens with Option+Space"),
    App(id: "com.openai.sky.dive", name: "Skydive", takes: [.controlSpace], why: "Skydive opens with Control+Space"),
    App(id: "com.raycast.macos", name: "Raycast", takes: [.optionSpace], why: "Raycast opens with Option+Space"),
    App(id: "com.runningwithcrayons.Alfred", name: "Alfred", takes: [.optionSpace], why: "Alfred opens with Option+Space"),
    App(id: "com.superduper.superwhisper", name: "superwhisper", takes: [.optionSpace], why: "superwhisper records with Option+Space"),
    App(id: "com.electron.wispr-flow", name: "Wispr Flow", takes: [.globe], why: "Wispr Flow listens while fn is held"),
    App(id: "com.humansongs.clicky", name: "HeyClicky", takes: [.doubleControl], why: "HeyClicky listens for taps of Control"),
    App(id: "com.1password.1password", name: "1Password", takes: [], why: ""),
    App(id: "com.anthropic.claudefordesktop", name: "Claude", takes: [], why: ""), // two taps of Option: one tap stays free
  ]

  struct Offer: Equatable { let chord: Chord; let clash: String? }

  // Everything that can be offered, the most comfortable free one first. `installed`: bundle ids.
  // `held`: what macOS or a running app really has. `globeFree`: fn does nothing by itself here.
  static func offers(installed: Set<String>, held: [String: String] = [:], globeFree: Bool) -> [Offer] {
    let all = Chord.offered.map { chord -> Offer in
      if let who = held[chord.name] { return Offer(chord: chord, clash: "\(who) uses it") }
      if let app = known.first(where: { installed.contains($0.id) && $0.takes.contains(chord) }) { return Offer(chord: chord, clash: app.why) }
      if chord == .globe && !globeFree { return Offer(chord: chord, clash: "macOS does something of its own with this key") }
      return Offer(chord: chord, clash: nil)
    }
    return all.filter { $0.clash == nil } + all.filter { $0.clash != nil }
  }
}
