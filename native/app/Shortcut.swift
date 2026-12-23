import AppKit
import Carbon.HIToolbox

enum Shortcut {
  static let choices: [(name: String, key: Int, modifiers: Int)] = [
    ("Control+Space", kVK_Space, controlKey), ("Control+Shift+Space", kVK_Space, controlKey | shiftKey),
    ("Option+Space", kVK_Space, optionKey), ("Control+Option+G", kVK_ANSI_G, controlKey | optionKey),
  ]
  private static var held: EventHotKeyRef?, heldName = ""

  private static func register(_ name: String) -> EventHotKeyRef? {
    guard let choice = choices.first(where: { $0.name == name }) else { return nil }
    var key: EventHotKeyRef?
    RegisterEventHotKey(UInt32(choice.key), UInt32(choice.modifiers), EventHotKeyID(signature: OSType(agentTag), id: 1), GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &key)
    return key
  }

  // Who has it already, or nil. macOS itself uses Control+Space on Macs with
  // more than one keyboard language.
  static func owner(of name: String) -> String? {
    guard name != heldName, let choice = choices.first(where: { $0.name == name }) else { return nil }
    var list: Unmanaged<CFArray>?
    if CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]],
      keys.contains(where: { ($0[kHISymbolicHotKeyEnabled] as? Bool ?? false) && $0[kHISymbolicHotKeyCode] as? Int == choice.key && $0[kHISymbolicHotKeyModifiers] as? Int == choice.modifiers }) { return "macOS" }
    guard let key = register(name) else { return "Another app" }
    UnregisterEventHotKey(key)
    return nil
  }

  // The first free one is kept, so it stays the same whatever runs later.
  static func use() {
    if !choices.contains(where: { $0.name == Settings.shortcut }) { Settings.shortcut = (choices.first { owner(of: $0.name) == nil } ?? choices[0]).name }
    guard Settings.shortcut != heldName else { return }
    if let held { UnregisterEventHotKey(held) }
    held = owner(of: Settings.shortcut) == nil ? register(Settings.shortcut) : nil
    heldName = held == nil ? "" : Settings.shortcut
  }
  static var works: Bool { held != nil }
  static var quitTitle: String { works ? "Quit Glide (Keep \(heldName))" : "Quit Glide" }
}
