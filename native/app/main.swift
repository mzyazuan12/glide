// Glide: a pointer that does things on your Mac when you type or say them.
//
//   Companion       decides what you see and what happens with what you say
//   NotchView       the notch, where Glide lives; Panel, Pages, Setup are in it
//   Pointer         the pointer beside your mouse; Shapes is how it looks
//   Captions        answers
//   Shortcut, Keys  how you call it
//   Ears, Words     listening, and the names it has learned from you
//   Engine          the program that asks the model and does the work (src/bar.js)

import AppKit

final class Glide: NSObject, NSApplicationDelegate, NSMenuItemValidation {
  private lazy var session = GlideSession { [weak self] in self?.closeGlide() }
  private var signals: [DispatchSourceSignal] = []

  func applicationDidFinishLaunching(_ note: Notification) {
    // Without a menu, copy and paste would not work in the text fields.
    let menu = NSMenu(), edit = NSMenuItem(), items = NSMenu(title: "Edit"), glide = NSMenuItem(), first = NSMenu()
    first.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
    first.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    first.addItem(withTitle: "Quit Glide", action: #selector(closeGlide), keyEquivalent: "q").target = self
    first.addItem(withTitle: "Quit Glide Completely", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").keyEquivalentModifierMask = [.command, .option]
    glide.submenu = first
    for (title, action, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] { items.addItem(withTitle: title, action: Selector((action)), keyEquivalent: key) }
    edit.submenu = items
    [glide, edit].forEach(menu.addItem)
    NSApp.mainMenu = menu
    guard testing == nil else { stage(); return }
    Shortcut.shared.act = { [weak self] act in self?.call(act) }
    Shortcut.shared.near = { [weak self] on in self?.session.current?.near(on) }
    Shortcut.shared.start()
    session.open(.launch)
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) {
      let gone = Leftovers.sweep(Leftovers.folder)
      if gone > 0 { journal("cache: removed \(gone) unfinished translations of a speech model") }
    }
  }
  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    if item.action == #selector(closeGlide) { item.title = Shortcut.quitTitle }
    return true
  }

  @objc private func showSettings() { session.current?.openSettings() }
  @objc private func closeGlide() {
    switch session.close(keepShortcut: Shortcut.works) {
    case .installing: return
    case .shortcutOnly: NSApp.deactivate()
    case .terminate: NSApp.terminate(nil)
    }
  }

  // After a normal quit only this is left, and a press brings Glide back.
  private func call(_ act: TapReader.Act) {
    switch act {
    case .tap: session.open(.shortcut)
    case .holdBegan: session.open(.hold)
    case .holdEnded: session.current?.hold(false)
    case .holdCancelled: session.current?.dropHold()
    }
  }

  func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
    session.open(.reopen)
    return false
  }
  func applicationWillTerminate(_ note: Notification) { session.current?.quit() }

  // Tests: the shortcut is a signal, and scenes come in as lines of JSON.
  private func stage() {
    let companion = session.make()
    signal(SIGUSR1, SIG_IGN)
    // Tests: say in the log when the windows could not react for a moment.
    if ProcessInfo.processInfo.environment["GLIDE_STALLS"] != nil {
      Thread.detachNewThread {
        while true {
          let asked = Date(), back = DispatchSemaphore(value: 0)
          DispatchQueue.main.async { back.signal() }
          back.wait()
          let ms = Int(Date().timeIntervalSince(asked) * 1000)
          if ms > 40 { journal("stall: \(ms) ms") }
          usleep(5000)
        }
      }
    }
    let press = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
    press.setEventHandler { [weak self] in self?.call(.tap) }
    press.resume()
    // SIGUSR2: the key goes down and is held; the next one lets it go.
    signal(SIGUSR2, SIG_IGN)
    let held = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
    var down = false
    held.setEventHandler { [weak self] in
      down.toggle()
      guard down else { self?.call(.holdEnded); return }
      self?.session.current?.near(true)
      DispatchQueue.main.asyncAfter(deadline: .now() + TapReader.limit) { self?.call(.holdBegan) }
    }
    held.resume()
    signals = [press, held]
    companion.start(.launch)
    DispatchQueue.global().async { [weak self] in
      while let line = readLine() {
        guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
        DispatchQueue.main.async { self?.session.current?.stage(message) }
      }
    }
  }
}

signal(SIGPIPE, SIG_IGN)
let app = NSApplication.shared
let glide = Glide()
app.setActivationPolicy(.accessory)
app.delegate = glide
app.run()
