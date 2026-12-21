// When you put a word right that Glide wrote for you, it remembers that word.
// Glide looks at the one field it typed into, for a minute at most, and only if
// what it typed is what you said. Nothing of it is kept but the word itself.

import AppKit

final class Watcher {
  var onLearn: ([String]) -> Void = { _ in }
  private var timer: Timer?, field: AXUIElement?, before = "", typed = "", until = Date(), seen = "", still = 0

  func stop() { timer?.invalidate(); timer = nil; field = nil; before = ""; typed = ""; seen = "" }

  func watch(typed texts: [String], heard: String) {
    stop()
    // Only words that were spoken can have been misheard.
    let said = Set(plain(heard).split(separator: " ").map(String.init))
    let words = texts.filter { text in let words = plain(text).split(separator: " ").map(String.init); return !words.isEmpty && Double(words.filter(said.contains).count) >= Double(words.count) * 0.6 }
    guard let text = words.last, AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return }
    let top = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(top, 0.15)
    guard let focused = Watcher.value(top, kAXFocusedUIElementAttribute) else { return }
    let element = focused as! AXUIElement
    guard Watcher.value(element, kAXSubroleAttribute) as? String != "AXSecureTextField", let now = Watcher.value(element, kAXValueAttribute) as? String, now.count < 20000, now.contains(text) else { return }
    field = element
    before = now
    seen = now
    typed = text
    until = Date().addingTimeInterval(60)
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.look() }
  }

  private static func value(_ element: AXUIElement, _ name: String) -> AnyObject? { var found: AnyObject?; return AXUIElementCopyAttributeValue(element, name as CFString, &found) == .success ? found : nil }

  private func look() {
    guard let field, Date() < until, let now = Watcher.value(field, kAXValueAttribute) as? String, !now.isEmpty else { stop(); return }
    if now != seen { seen = now; still = 0; return } // somebody is writing
    still += 1
    guard now != before, still >= 2 else { return }
    // The line Glide typed, as it is now: between what stood before and after it.
    guard let was = before.range(of: typed, options: .backwards) else { stop(); return }
    let head = String(before[..<was.lowerBound]), tail = String(before[was.upperBound...])
    guard now.hasPrefix(head), now.count >= head.count else { stop(); return }
    var part = String(now.dropFirst(head.count))
    if !tail.isEmpty, part.hasSuffix(tail) { part = String(part.dropLast(tail.count)) }
    let learned = Words.shared.learn(heard: typed, corrected: String(part.prefix(typed.count + 80)))
    if !learned.isEmpty { stop(); onLearn(learned) } else { before = now; if !now.contains(typed) { typed = part } }
  }
}
