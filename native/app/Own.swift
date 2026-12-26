import AppKit
import ServiceManagement

// Glide's own settings, changed by saying so (src/own.js reads the words).
extension Companion {
  func change(_ name: String, to value: String) {
    let on = value == "on"
    switch name {
    case "voice": voiceMode(on)
    case "follows": Settings.follows = on; panel.onPlace()
    case "color" where Shape.art.contains { Palette.has($0, value) }:
      if !Shape.art.contains(Settings.shape) || !Palette.has(Settings.shape, value) { Settings.shape = [.liquid, .aero, .dream].first { Palette.has($0, value) } ?? .usual }
      Settings.wear(value, Settings.shape)
      panel.onLook()
    case "color": guard let tint = Tint(hex: value) else { return }; if !Settings.shape.plain { Settings.shape = .usual }; Settings.tint = tint; panel.onLook()
    case "figure":
      guard let shape = Shape(rawValue: value), Shape.ready.contains(shape) else { later { $0.show(.look) }; return }
      Settings.shape = shape
      panel.onLook()
    case "size": Settings.size = value == "+" ? Settings.size + 1 : value == "-" ? Settings.size - 1 : Int(value) ?? 1; panel.onLook()
    case "thinking": Settings.effort = value; panel.choice.effort = value; panel.choice.onChange()
    // More freedom takes a click on the switch itself.
    case "permission": if value == "bypass" { later { $0.show(.permissions) } } else { Settings.permission = value; panel.permission = value; panel.choice.onChange() }
    case "terminal": if on { later { $0.show(.permissions) } } else { Settings.terminal = false; panel.choice.onChange() }
    case "login": if testing == nil { if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() } }
    case "page": later { $0.show(Panel.Page(rawValue: value) ?? .home) }
    case "update": later { $0.show(.about); $0.panel.onUpdate() }
    case "quit": later { value == "all" ? NSApp.terminate(nil) : $0.onClose() }
    case "restart":
      guard testing == nil else { return }
      let start = Process()
      start.executableURL = URL(fileURLWithPath: "/bin/sh")
      start.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
      try? start.run()
      later { _ in NSApp.terminate(nil) }
    default: return
    }
    journal("setting by words: \(name)")
  }
  // Once it has been said what happens.
  private func later(_ work: @escaping (Companion) -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in if let self { work(self) } } }
}

// Whose click it is. Glide's helper clicks for a model, and what it sends has its
// sender written on it: it cannot give the model more freedom.
enum Hand {
  static var pressed: Bool { NSApp.currentEvent?.cgEvent.map { !own($0) } ?? true }
  static func own(_ event: CGEvent) -> Bool {
    let sender = pid_t(event.getIntegerValueField(.eventSourceUnixProcessID))
    guard sender > 0 else { return false }
    var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    return proc_pidpath(sender, &path, UInt32(path.count)) > 0 && String(cString: path).hasSuffix("/livedesk")
  }
}
