// Glide: a pointer that does things on your Mac when you type or say them.
//
//   Companion       what you see: the pointer and the bubble under it
//   Ears, Words     listening, and the names it has learned from you
//   Engine          the program that asks the model and does the work (src/bar.js)
//   Setup           the first time you open Glide

import AppKit
import Carbon.HIToolbox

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
    var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, _, me in Unmanaged<Glide>.fromOpaque(me!).takeUnretainedValue().call(); return noErr }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), nil)
    Shortcut.use()
    let companion = session.open(.launch)
    if !Shortcut.works && Settings.welcomed && !Settings.model.isEmpty { companion.tell("Another app uses \(Settings.shortcut) now. You can pick a different shortcut in Settings.") }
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

  private func call() { session.open(.shortcut) }

  func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if session.current == nil || !hasVisibleWindows || Settings.welcomed { session.open(.reopen) }
    return false
  }
  func applicationWillTerminate(_ note: Notification) { session.current?.quit() }

  // Tests: the shortcut is a signal, and scenes come in as lines of JSON.
  private func stage() {
    let companion = session.make()
    signal(SIGUSR1, SIG_IGN)
    let press = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
    press.setEventHandler { [weak self] in self?.call() }
    press.resume()
    signals = [press]
    if testing == "settings" { companion.settings.show() } else if testing == "words" { companion.settings.show(.words) } else if testing == "voice" { companion.settings.show(.voice) } else if testing!.hasPrefix("setup") { companion.setup.show(SetupWindow.Step(rawValue: Int(testing!.dropFirst(5)) ?? 0) ?? .welcome) } else { companion.show(typing: false) }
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
