// The app delegate owns the global shortcut for the whole login session.
// Quit can release the entire companion without losing that registration.
final class GlideSession {
  enum Open { case launch, reopen, shortcut, hold }
  enum Close { case shortcutOnly, terminate, installing }

  private(set) var current: Companion?
  private let onClose: () -> Void
  init(onClose: @escaping () -> Void) { self.onClose = onClose }

  func make() -> Companion {
    let companion = Companion()
    companion.onClose = onClose
    current = companion
    return companion
  }

  @discardableResult
  func open(_ reason: Open) -> Companion {
    if let current {
      switch reason {
      case .shortcut: current.shortcut()
      case .hold: current.hold(true)
      default: current.show(typing: true)
      }
      return current
    }
    let companion = make()
    companion.start(reason)
    return companion
  }

  func close(keepShortcut: Bool) -> Close {
    guard let current else { return .terminate }
    guard !current.installing else { return .installing }
    guard keepShortcut else { return .terminate }
    self.current = nil
    current.quit()
    return .shortcutOnly
  }
}

// The first selection wins, even if closing the window re-enters the callback.
final class FirstTask {
  private var chosen = false
  func choose(_ text: String, start: (String) -> Void) {
    guard !chosen else { return }
    chosen = true
    start(text)
  }
}
