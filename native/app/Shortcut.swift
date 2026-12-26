// Listens for the shortcut (Keys.swift says what a press means).
//
// One key alone, such as the right Option key, is heard by an event tap that only
// listens: it never holds a key back. macOS switches such a tap off now and then,
// so it is looked after. Combinations are registered with macOS, and when another
// app has the one you chose, Glide says who and tries again until it is free.

import AppKit
import Carbon.HIToolbox
import os

// States and times for finding faults, in the Mac's own log: never what was said, typed or seen.
//   log stream --predicate 'subsystem == "dev.glide.app"'
private let journal = Logger(subsystem: "dev.glide.app", category: "app")
func journal(_ text: String) { journal.notice("\(text, privacy: .public)") }

extension Settings {
  static var chord: Chord {
    get { defaults.data(forKey: "chord").flatMap { try? JSONDecoder().decode(Chord.self, from: $0) } ?? .rightOption }
    set { if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: "chord") } }
  }
}

final class Shortcut {
  static let shared = Shortcut()
  static let changed = Notification.Name("glide.shortcut")

  var act: (TapReader.Act) -> Void = { _ in }
  var near: (Bool) -> Void = { _ in } // the key is down, and may be held; or it meant something else
  var typed: () -> Void = {} // a key was pressed anywhere; which one is not looked at

  // ── What you see of it ──

  private(set) var works = false { didSet { if works != oldValue { tell() } } }
  private(set) var clash = ""  { didSet { if clash != oldValue { tell() } } }  // who has it, when it does not work
  private(set) var spare = false { didSet { if spare != oldValue { tell() } } } // Control+Option+G stands in
  private func tell() { NotificationCenter.default.post(name: Shortcut.changed, object: nil) }
  var name: String { works && !spare ? Settings.chord.name : spare ? Chord.spare.name : "" }
  static var works: Bool { shared.works || shared.spare }
  static var quitTitle: String { works ? "Quit Glide (Keep \(shared.name))" : "Quit Glide" }

  // ── Starting ──

  private var watch: Timer?, observers: [(NotificationCenter, NSObjectProtocol)] = []
  private var started = false

  func start() {
    guard testing == nil, !started else { return }
    started = true
    var kinds = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)), EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
    InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
      Unmanaged<Shortcut>.fromOpaque(me!).takeUnretainedValue().hot(GetEventKind(event) == UInt32(kEventHotKeyPressed))
      return noErr
    }, 2, &kinds, Unmanaged.passUnretained(self).toOpaque(), nil)
    // Another app that starts or quits may take or free a combination; after sleep or a locked
    // screen macOS may have switched the tap off.
    let space = NSWorkspace.shared.notificationCenter, own = NotificationCenter.default, wide = DistributedNotificationCenter.default()
    let on: (NotificationCenter, Notification.Name, Double) -> Void = { center, name, wait in
      self.observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self?.check() } }))
    }
    for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] { on(space, name, 1.5) }
    for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] { on(space, name, 0.6) }
    on(own, NSApplication.didChangeScreenParametersNotification, 0.6)
    on(wide, Notification.Name("com.apple.screenIsUnlocked"), 0.6)
    on(wide, Notification.Name("com.apple.accessibility.api"), 0.5) // a permission changed
    let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.glance() }
    timer.tolerance = 2
    RunLoop.main.add(timer, forMode: .common)
    watch = timer
    use()
  }

  // The shortcut was changed, or somebody wants to know that it works.
  func use() {
    let chord = Settings.chord
    reader = TapReader(taps: chord.taps)
    letGo(1)
    check()
  }

  private var turns = 0, said = ""
  // Cheap, every few seconds: is the tap still on, and does a password field hide the keys? A
  // combination somebody else had is asked for again every half minute.
  private func glance() {
    turns += 1
    if tap.broken || (Settings.chord.kind == .modifier && AXIsProcessTrusted() != tap.runs) || IsSecureEventInputEnabled() != secret || (!works && turns % 6 == 0) { check() }
  }

  private(set) var secret = false // a password field has the keyboard: macOS shows nobody the keys
  func check() {
    guard testing == nil, started else { return }
    let chord = Settings.chord, trusted = AXIsProcessTrusted()
    secret = IsSecureEventInputEnabled()
    if trusted { tap.start(self) } else { tap.stop() }
    if chord.kind == .modifier {
      works = tap.runs
      clash = works ? "" : trusted ? "macOS does not show Glide the keys yet." : "One key alone works as soon as Accessibility is on."
    } else {
      if held[1] == nil { hold(1, chord) }
      works = held[1] != nil
      clash = works ? "" : "\(Shortcut.owner(chord) ?? "Another app") uses \(chord.name) now. Glide takes it as soon as it is free."
    }
    // Something always works, unless even that is taken.
    let needed = !works || (chord.kind == .modifier && secret)
    if needed { if held[2] == nil && chord != .spare { hold(2, .spare) } } else { letGo(2) }
    spare = needed && held[2] != nil
    let now = "shortcut: accessibility \(trusted), works \(works), stand-in \(spare), password field \(secret)"
    if now != said { said = now; journal(now) }
  }

  // ── Combinations ──

  private var held: [Int: EventHotKeyRef] = [:]
  private func hold(_ id: Int, _ chord: Chord) {
    var key: EventHotKeyRef?
    if RegisterEventHotKey(UInt32(chord.key), UInt32(chord.modifiers), EventHotKeyID(signature: OSType(agentTag), id: UInt32(id)), GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &key) == noErr { held[id] = key }
  }
  private func letGo(_ id: Int) { if let key = held.removeValue(forKey: id) { UnregisterEventHotKey(key) } }

  // The second one never disturbs the first: only one is pressed at a time.
  private var combining = false
  private func hot(_ down: Bool) { guard recorder == nil else { return }; combining = down; feed(down ? .down : .up, combination: true) }

  // Who has a combination already, or nil. macOS itself uses Control+Space on Macs with more than
  // one keyboard language.
  static func owner(_ chord: Chord) -> String? {
    guard chord.kind == .combination, testing == nil else { return nil }
    if shared.held[1] != nil && Settings.chord == chord { return nil }
    var list: Unmanaged<CFArray>?
    if CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]],
      keys.contains(where: { ($0[kHISymbolicHotKeyEnabled] as? Bool ?? false) && $0[kHISymbolicHotKeyCode] as? Int == chord.key && $0[kHISymbolicHotKeyModifiers] as? Int == chord.modifiers }) { return "macOS" }
    var key: EventHotKeyRef?
    guard RegisterEventHotKey(UInt32(chord.key), UInt32(chord.modifiers), EventHotKeyID(signature: OSType(agentTag), id: 9), GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &key) == noErr, let key else {
      let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
      return Shortcuts.known.first { running.contains($0.id) && $0.takes.contains(chord) }?.name ?? "Another app"
    }
    UnregisterEventHotKey(key)
    return nil
  }

  // ── What is taken on this Mac ──

  static var globeFree: Bool { (UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleFnUsageType") as? Int ?? 1) == 0 }

  static func offers() -> [Shortcuts.Offer] {
    if testing != nil { return Shortcuts.offers(installed: ["com.openai.codex", "com.electron.wispr-flow", "com.humansongs.clicky"], globeFree: false) }
    let installed = Set(Shortcuts.known.map(\.id).filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil })
    var held: [String: String] = [:]
    for chord in Chord.offered { if let who = owner(chord) { held[chord.name] = who } }
    // Two taps of Control can start Apple's own dictation.
    if let all = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys"), let one = all["164"] as? [String: Any], one["enabled"] as? Bool == true,
       let value = one["value"] as? [String: Any], let numbers = value["parameters"] as? [Int], numbers.first == 262144 { held[Chord.doubleControl.name] = "Dictation" }
    return Shortcuts.offers(installed: installed, held: held, globeFree: globeFree)
  }

  // ── One key alone ──

  private let tap = KeyTap()
  private var reader = TapReader(), timer: Timer?
  // While somebody picks a shortcut by pressing it, every key goes there.
  var recorder: ((Int, UInt64) -> Void)?

  fileprivate func flags(_ code: Int, _ flags: UInt64) {
    if let recorder { recorder(code, flags); return }
    let chord = Settings.chord
    guard chord.kind == .modifier else { return }
    let twin = chord == .doubleControl && code == 62 // either Control key will do
    if code == chord.key || twin {
      let mask: UInt64 = twin ? 0x2000 : chord.mask, down = flags & mask != 0
      // With another modifier it is part of a shortcut.
      if down && flags & (Chord.anyModifier & ~mask) != 0 { feed(.other); return }
      feed(down ? .down : .up)
    } else { feed(.other) }
  }
  fileprivate func other(key: Bool) { feed(.other); if key { typed() } }

  private func feed(_ event: TapReader.Event, combination: Bool = false) {
    if event == .other && (combining || Settings.chord.kind == .combination) { return } // its own keys, seen by the tap
    if combination && event == .down { reader = TapReader() }
    let now = CACurrentMediaTime()
    if let done = reader.take(event, at: now) { journal("shortcut: \(done)"); act(done) }
    if event == .down { if reader.deadline != nil { near(true) } } else if event == .other { near(false) }
    if combination && event == .up { reader = TapReader(taps: Settings.chord.taps) }
    timer?.invalidate()
    timer = nil
    guard let deadline = reader.deadline else { return }
    let made = Timer(timeInterval: max(0.001, deadline - now), repeats: false) { [weak self] _ in if let self, let done = self.reader.tick(at: CACurrentMediaTime()) { journal("shortcut: \(done)"); self.act(done) } }
    RunLoop.main.add(made, forMode: .common)
    timer = made
  }
}

// The tap lives on a thread of its own, so that a busy window never makes the
// keyboard wait and macOS has no reason to switch it off.
private final class KeyTap {
  private var port: CFMachPort?, loop: CFRunLoop?
  private weak var owner: Shortcut?
  private var last = 0.0 // belongs to the tap's thread
  private var failed = false
  var runs: Bool { port.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
  var broken: Bool { port != nil && !runs }

  func start(_ owner: Shortcut) {
    self.owner = owner
    if let port {
      if CGEvent.tapIsEnabled(tap: port) { return }
      CGEvent.tapEnable(tap: port, enable: true)
      if CGEvent.tapIsEnabled(tap: port) { return }
      stop() // it does not come back: a new one, of the other kind
      failed = true
    }
    let wanted: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
    let mask = wanted.reduce(CGEventMask(0)) { $0 | 1 << CGEventMask($1.rawValue) }
    let call: CGEventTapCallBack = { _, type, event, me in
      let tap = Unmanaged<KeyTap>.fromOpaque(me!).takeUnretainedValue()
      switch type {
      case .tapDisabledByTimeout, .tapDisabledByUserInput: if let port = tap.port { CGEvent.tapEnable(tap: port, enable: true) }
      case .flagsChanged:
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode)), flags = event.flags.rawValue
        tap.last = 0
        if event.getIntegerValueField(.eventSourceUserData) != agentTag { DispatchQueue.main.async { tap.owner?.flags(code, flags) } }
      default:
        let key = type == .keyDown, now = CACurrentMediaTime()
        // Somebody writes: that is worth knowing once in a while, not for every letter.
        if key && event.flags.rawValue & (Chord.anyModifier | 0x800000) == 0 && now - tap.last < 0.5 { break }
        tap.last = now
        if event.getIntegerValueField(.eventSourceUserData) != agentTag { DispatchQueue.main.async { tap.owner?.other(key: key) } }
      }
      return Unmanaged.passUnretained(event)
    }
    let me = Unmanaged.passUnretained(self).toOpaque()
    // Only listening is enough, but macOS wants Input Monitoring for that, and without it hands out
    // a tap that is off and stays off. A tap that could change events works with Accessibility
    // alone; this one passes every event on as it is.
    let quiet = CGPreflightListenEventAccess() && !failed
    let made = quiet ? CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask, callback: call, userInfo: me) : nil
    guard let made = made ?? CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap, eventsOfInterest: mask, callback: call, userInfo: me) else { journal("keys: macOS gives no tap"); return }
    journal("keys: \(quiet ? "listening tap" : "tap with accessibility")")
    port = made
    CGEvent.tapEnable(tap: made, enable: true)
    let thread = Thread { [weak self] in
      let source = CFMachPortCreateRunLoopSource(nil, made, 0)
      CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
      self?.loop = CFRunLoopGetCurrent()
      CGEvent.tapEnable(tap: made, enable: true)
      CFRunLoopRun()
    }
    thread.name = "glide.keys"
    thread.qualityOfService = .userInteractive
    thread.stackSize = 1 << 17
    thread.start()
  }

  func stop() {
    guard let port else { return }
    CGEvent.tapEnable(tap: port, enable: false)
    CFMachPortInvalidate(port)
    if let loop { CFRunLoopStop(loop) }
    self.port = nil
    loop = nil
  }
}
