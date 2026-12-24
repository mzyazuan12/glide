// What you see of Glide, and what it does with what you say.
//
//   Island    the notch: at rest barely wider than the camera; it opens for what
//             you say, for the step it is at, for a question, and for its pages
//   Buddy     the pointer: beside your mouse, or where the work is
//   Captions  answers, near the lower middle of the screen
//
// This class decides which of them says what. Everything it knows comes from the
// microphone (Ears), the shortcut and the engine (src/bar.js).

import AppKit
import SwiftUI

final class Field: NSTextField { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

final class Companion: NSObject, NSTextFieldDelegate {
  private enum State { case resting, listening, running, asking, question, finished, update, suggest, hint }

  // ── Parts ──
  private let island: Island, buddy = Buddy(), captions = Captions()
  let panel = Panel()
  private var body: Host<PanelBody>?, rail: Host<Rail>?
  private let field = Field(), line = NSTextField(wrappingLabelWithString: ""), question = NSTextField(wrappingLabelWithString: ""), more = NSTextField(wrappingLabelWithString: ""), learned = NSTextField(labelWithString: "")
  private let box = NSView(), mic = Sign(), stop = Pill("Stop", symbol: "stop.fill", small: true), fix = Pill("Open Permissions", strong: true), undo = Pill("Undo", small: true), send = Pill("Send", symbol: "arrow.up", strong: true)
  private var choices: [Pill] = []
  private let engine = Engine(), ears = Ears(), watcher = Watcher(), update = Update()
  var onClose: () -> Void = {}
  var installing: Bool { update.busy }
  private var observers: [(NotificationCenter, NSObjectProtocol)] = [], monitors: [Any] = []
  private var closed = false

  // ── What is going on ──
  private var state = State.resting { didSet { engine.busy = working; watchSilence() } }
  private var working: Bool { [.listening, .running, .asking, .question].contains(state) }
  private var open = false          // there is a line to talk or write into
  private var paged = false         // the panel with its pages is open
  private var pointing = false      // its marks are on the screen and do the talking
  private var detail = false        // the mouse rests on it while it works: more to see
  private var opening = false       // the microphone is being switched on
  private var holding = false       // the shortcut is held down while somebody talks
  private var task = "", spokenTask = "", aloud = "", composing = false, problem = false
  private var learnedNow: [String] = [], learnedSeen = false
  private var suggestion: (id: String, name: String)?, later: (id: String, name: String, why: String)?
  private var fold: Timer?, silence: Timer?
  private static let patience = Double(ProcessInfo.processInfo.environment["GLIDE_PATIENCE"] ?? "") ?? 60 // seconds

  override init() {
    Displays.look()
    island = Island(Notch.current() ?? Notch(display: CGRect(x: 0, y: 0, width: 1440, height: 900), visible: CGRect(x: 0, y: 0, width: 1440, height: 875), inset: 0))
    super.init()
    buddy.home = { [weak self] in self?.island.notch.tip ?? .zero }
    buddy.onHome = { [weak self] here in self?.island.glyph.away = !here }
    buddy.covered = { [weak self] mouse in guard let self else { return false }; return self.island.contains(mouse) || self.captions.contains(mouse) }
    island.moved = { [weak self] in self?.mouseMoved(nil) }
    island.press = { [weak self] in self?.pressed() }
    island.goBack = { [weak self] in self?.panel.go(.home) }
    island.menuFor = { [weak self] event in if let self { self.menu(event) } }
    captions.speaking = { Voice.shared.talks }

    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.textColor = Ink.first
    field.font = .systemFont(ofSize: 15)
    field.cell?.wraps = true
    field.cell?.isScrollable = false
    field.cell?.usesSingleLineMode = false
    field.lineBreakMode = .byWordWrapping
    field.maximumNumberOfLines = 0
    field.setAccessibilityLabel("Ask or tell Glide")
    field.delegate = self
    line.font = .systemFont(ofSize: 13.5, weight: .medium)
    line.textColor = Ink.first
    line.isSelectable = false
    line.maximumNumberOfLines = 6
    question.font = .systemFont(ofSize: 15, weight: .semibold)
    question.textColor = Ink.first
    question.isSelectable = false
    question.maximumNumberOfLines = 6
    more.font = .systemFont(ofSize: 13)
    more.textColor = Ink.second
    more.isSelectable = false
    more.maximumNumberOfLines = 4
    learned.font = .systemFont(ofSize: 12.5)
    learned.textColor = Ink.second
    box.wantsLayer = true
    box.layer?.cornerCurve = .continuous
    box.layer?.backgroundColor = Ink.box.cgColor
    for view in [box, line, question, more, field, mic, send, stop, fix, learned, undo] as [NSView] { view.wantsLayer = true; view.isHidden = true; island.sheet.addSubview(view) }
    mic.press = { [weak self] in self?.toggleTalk() }
    island.sign.press = { [weak self] in self?.toggleTalk() }
    send.press = { [weak self] in self?.submit(later: false) }
    stop.press = { [weak self] in self?.halt() }
    fix.press = { [weak self] in self?.show(.permissions) }
    undo.press = { [weak self] in if let self { Words.shared.undo(self.learnedNow); self.learnedNow = []; self.arrange() } }

    panel.choice.onChange = { [weak self] in self?.engine.renew() }
    panel.choice.onCheck = { [weak self] in self?.engine.send(["type": "check"]) }
    panel.keys.takeKeys = { [weak self] in self?.island.panel.mayType = true; self?.island.panel.makeKey() }
    panel.links.send = { [weak self] in self?.engine.send($0) }
    panel.onHeight = { [weak self] in if let self, self.paged { self.arrange() } }
    panel.onLook = { [weak self] in self?.buddy.dress(); self?.island.glyph.dress() }
    panel.onPlace = { [weak self] in self?.buddy.settle() }
    panel.onTalk = { [weak self] on in self?.voiceMode(on) }
    panel.onTask = { [weak self] task in self?.begin(with: task) }
    panel.onGo = { [weak self] page in self?.turned(to: page) }
    panel.onUpdate = { [weak self] in self?.renew() }
    panel.onCheck = { [weak self] done in self?.update.check { newer in done(newer == nil ? "GitHub did not answer. Try again later." : newer == true ? "" : "This is the newest Glide.") } }
    panel.onSetup = { [weak self] in self?.setUp(.tool) }
    panel.onQuit = { [weak self] all in all ? NSApp.terminate(nil) : self?.onClose() }
    panel.onDone = { [weak self] task in self?.welcomed(task) }
    panel.onAllowed = { [weak self] in
      guard let self else { return }
      self.shut()
      Shortcut.shared.use()
      self.ears.getReady()
      if self.panel.steps.again == .updated { Settings.hinted = false } // the shortcut is another one now
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.hint() }
    }

    update.onFound = { [weak self] in
      guard let self else { return }
      self.panel.news = self.update.waits ? self.update.found?.version ?? "" : ""
      // Not into a task, a sentence or something half written: then the sign says it.
      if !self.closed && !self.open && !self.paged && !self.working && !self.written && !self.ears.on && self.state != .update { self.offer(); self.foldLater(15) }
    }
    Engine.color = "#" + Settings.tint.hex
    engine.onMessage = { [weak self] message in self?.receive(message) }
    ears.onOpen = { [weak self] in self?.watchSilence(); self?.arrange(); self?.engine.prime() }
    ears.onVoice = { [weak self] on in self?.voice(on) }
    ears.onLevel = { [weak self] level in self?.loud(level) }
    ears.onText = { [weak self] text in self?.heard(text) }
    ears.onTrouble = { [weak self] why in self?.note(why) }
    Voice.shared.trouble = { [weak self] why in self?.note(why) }
    Voice.shared.onTalk = { [weak self] on in self?.ears.mute(on) }
    watcher.onLearn = { [weak self] words in self?.tell(learned: words) }

    watch(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.displaysChanged() }
    watch(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification) { [weak self] in self?.buddy.check() }
    watch(NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification) { [weak self] in self?.buddy.check() }
    watch(.default, NSMenu.didBeginTrackingNotification) { [weak self] in self?.menuOpen = true }
    watch(.default, NSMenu.didEndTrackingNotification) { [weak self] in self?.menuOpen = false }
    watch(.default, Shortcut.changed) { [weak self] in if let self, self.state == .hint { self.arrange() } }
    Shortcut.shared.typed = { [weak self] in DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self?.buddy.check() } } // macOS hides the mouse pointer while you write
  }

  private func watch(_ center: NotificationCenter, _ name: Notification.Name, _ then: @escaping () -> Void) { observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in then() })) }

  private func displaysChanged() {
    guard !closed else { return }
    Displays.look()
    if let notch = Notch.current() { island.move(to: notch) }
    panel.room = island.notch.room
    arrange()
    buddy.settle()
  }

  // ── The mouse ──

  private var near = false, menuOpen = false, byHover = false
  private var dwell: Timer?, leave: Timer?

  // Tests can let the parked pointer follow the real mouse, to measure what that costs.
  private static let onlyPointer = testing != nil && ProcessInfo.processInfo.environment["GLIDE_QA_MOUSE"] != nil
  private func watchMouse() {
    guard testing == nil || Companion.onlyPointer, monitors.isEmpty else { return }
    let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
    if let one = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] event in self?.mouseMoved(event) }) { monitors.append(one) }
    if let one = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] event in self?.mouseMoved(event); return event }) { monitors.append(one) }
    // A click anywhere else puts the panel away.
    if let one = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in self?.clickedElsewhere(event) }) { monitors.append(one) }
    if let one = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown], handler: { [weak self] event in self?.own(event) ?? event }) { monitors.append(one) }
  }

  private func mouseMoved(_ event: NSEvent?) {
    if Companion.onlyPointer { buddy.mouse(at: NSEvent.mouseLocation) }
    guard !closed, testing == nil else { return }
    mouseMoved(to: NSEvent.mouseLocation, agent: event?.cgEvent?.getIntegerValueField(.eventSourceUserData) == agentTag)
  }
  private func mouseMoved(to mouse: CGPoint, agent: Bool = false) {
    buddy.mouse(at: mouse)
    captions.mouse(at: mouse)
    // The notch is on the display the mouse is on, unless somebody is busy in it.
    if !paged && field.currentEditor() == nil, let display = Displays.at(mouse), display != island.notch.display, let screen = Displays.screen(at: mouse) {
      island.move(to: Notch.on(screen))
      panel.room = island.notch.room
      buddy.settle()
    }
    // What Glide clicks itself goes through the notch to what is behind it.
    island.yield(mouse, blocked: agent && working)
    let inside = !agent && island.contains(mouse)
    guard inside != near else { return }
    near = inside
    inside ? came() : left()
  }

  private func came() {
    leave?.invalidate()
    island.lean(true)
    guard !paged, NSEvent.pressedMouseButtons == 0, !update.busy else { return }
    if state == .running || state == .asking { dwell = later(0.12) { [weak self] in guard let self, self.near else { return }; self.detail = true; self.arrange() }; return }
    // Over a film the top edge is touched by accident: there it takes a click.
    guard [.resting, .finished, .hint].contains(state), !Buddy.fullScreen(island.notch.display) else { return }
    if state == .finished { fold?.invalidate() }
    dwell = later(0.16) { [weak self] in
      guard let self, self.near, !self.paged, !self.working, NSEvent.pressedMouseButtons == 0, !(self.open && self.ears.on) else { return }
      self.byHover = true
      self.show()
    }
  }

  private func left() {
    dwell?.invalidate()
    island.lean(false)
    if detail && !written { leave = later(0.3) { [weak self] in guard let self, !self.near else { return }; self.detail = false; self.arrange() } }
    guard paged, byHover else { return }
    leave = later(0.32) { [weak self] in
      guard let self, !self.near, self.byHover, self.paged, !self.menuOpen, !self.written, !self.island.panel.isKeyWindow else { return }
      self.shut()
    }
  }

  private func clickedElsewhere(_ event: NSEvent) {
    guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != agentTag else { return }
    if paged && !panel.setup && !menuOpen { shut() }
    if state == .hint { clear() }
  }

  // Keys and clicks in Glide's own windows.
  private func own(_ event: NSEvent) -> NSEvent? {
    if event.type == .leftMouseDown { if event.window === island.panel { byHover = false }; return event }
    guard event.keyCode == 53, event.window === island.panel, !panel.keys.recording, field.currentEditor() == nil else { return event }
    if panel.setup && paged { shut(); return nil }
    if paged { panel.page == .home ? shut() : panel.go(.home) } else { putAway() }
    return nil
  }

  private func later(_ seconds: Double, _ then: @escaping () -> Void) -> Timer {
    let timer = Timer(timeInterval: seconds, repeats: false) { _ in then() }
    RunLoop.main.add(timer, forMode: .common)
    return timer
  }

  // A click on the part around the camera.
  private func pressed() {
    byHover = false
    if panel.setup && paged { shut(); return } // it goes on there the next time
    if working { detail = true; arrange(); write(); return }
    if state == .update { offer(); return }
    paged ? shut() : show()
    if paged { write() }
  }

  // ── The panel ──

  // Opens the notch at a page. The keyboard stays where it is until somebody clicks or writes.
  func show(_ page: Panel.Page = .home) {
    guard !closed, !update.busy else { return }
    guard Settings.welcomed || testing != nil else { setUp(); return }
    fold?.invalidate()
    if [.finished, .hint, .update, .suggest].contains(state) { settleDown() }
    guard !working else { arrange(); return }
    if !paged { island.fade() }
    panel.choice.fill()
    panel.room = island.notch.room
    panel.setup = false
    let was = paged
    paged = true
    if !was { panel.page = page; panel.opened = nil; panel.onGo(page) } else { panel.go(page) }
    build()
    island.panel.mayType = true
    arrange()
    if page != .home { panel.access.watch(page == .permissions) }
  }

  private func build() {
    guard body == nil else { return }
    let body = Host(rootView: PanelBody(panel: panel)), rail = Host(rootView: Rail(panel: panel))
    for (view, place) in [(body as NSView, island.body), (rail as NSView, island.rail)] {
      view.frame = place.bounds
      view.autoresizingMask = [.width, .height]
      place.addSubview(view)
    }
    body.sizingOptions = []
    rail.sizingOptions = []
    self.body = body
    self.rail = rail
  }

  private func shut() {
    if paged { island.fade() }
    paged = false
    byHover = false
    panel.access.watch(false)
    panel.keys.record(false)
    panel.links.busy = []
    if panel.setup { panel.steps.leave(); panel.setup = false }
    if Engine.color != "#" + Settings.tint.hex { Engine.color = "#" + Settings.tint.hex; engine.renew() }
    if ears.on && !Settings.talk { talk(false) }
    open = ears.on && !field.stringValue.isEmpty
    giveKeysBack()
    arrange()
    panel.page = .home
    // Nobody has opened it for a while: its views are not kept.
    letGo?.invalidate()
    letGo = later(45) { [weak self] in
      guard let self, !self.paged else { return }
      self.body?.removeFromSuperview()
      self.rail?.removeFromSuperview()
      self.body = nil
      self.rail = nil
    }
  }
  private var letGo: Timer?

  private func turned(to page: Panel.Page) {
    if page != .home { byHover = false } // somebody is looking for something: it stays
    if page == .ai { panel.choice.searching = Settings.tools.isEmpty; engine.send(["type": "find"]) }
    if page != .home && field.currentEditor() != nil { island.panel.makeFirstResponder(nil) }
    if paged { arrange() }
  }

  // ── The first time ──

  func setUp(_ step: SetupState.Step? = nil, again: SetupState.Again = .no) {
    guard !closed else { return }
    fold?.invalidate()
    talk(false)
    settleDown()
    panel.choice.fill()
    panel.choice.searching = true
    engine.send(["type": "find"])
    panel.room = island.notch.room
    panel.setup = true
    panel.steps.begin(step, again: again)
    paged = true
    byHover = false
    build()
    island.panel.mayType = true
    arrange()
  }

  private func welcomed(_ task: String) {
    shut()
    engine.renew()
    Shortcut.shared.use()
    Settings.hinted = true
    if task.isEmpty { show(); write() } else { begin(with: task) }
  }

  // Starts a task that is complete as it is, with one click.
  private func begin(with task: String) {
    guard !closed, !installing else { return }
    guard !Settings.model.isEmpty || testing != nil else { setUp(.tool); return }
    // It must never be learned as a correction of what was said before.
    fold?.invalidate()
    if working { engine.send(["type": "submit", "text": task, "later": true]); return }
    captions.dismiss()
    if paged { shut() }
    ask("", [])
    spokenTask = ""
    self.task = task
    pointing = false
    open = ears.on
    state = .running
    say(task)
    arrange()
    sendTask(task, later: false)
  }

  // Said once: where Glide lives.
  private func hint() {
    guard !Settings.hinted, state == .resting, !paged, !open else { return }
    if testing == nil { Settings.hinted = true }
    state = .hint
    arrange()
    foldLater(9)
  }

  // ── What is in the notch ──

  private func size(_ label: NSTextField, _ width: CGFloat) -> NSSize {
    let fits = label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 1000))
    return NSSize(width: min(width, ceil(fits.width) + 1), height: ceil(fits.height))
  }
  private func fieldHeight(_ width: CGFloat, most: CGFloat) -> CGFloat {
    let line = ceil(field.font!.ascender - field.font!.descender + field.font!.leading) + 1
    guard !field.stringValue.isEmpty else { return line }
    // The cell leaves out a line that does not fit by a hair, so it is the one to ask.
    return min(most, max(line, ceil(field.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 9000)).height)))
  }

  // Puts everything in its place, counted from below the camera, and opens the
  // notch as far as that needs.
  func arrange() {
    guard !closed else { return }
    let listening = ears.on || ears.starting || opening || pretend, notch = island.notch
    buddy.mood = state == .running ? .thinking : listening ? .listening : .still
    var scene = Island.Scene(), shown: [NSView] = [], high: CGFloat = 0
    let side: CGFloat = 20
    func put(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ wide: CGFloat? = nil, _ tall: CGFloat? = nil) {
      view.frame = NSRect(x: x, y: y, width: wide ?? view.frame.width, height: tall ?? view.frame.height)
      high = max(high, view.frame.maxY)
      shown.append(view)
    }
    // A line to write in, in a box with its buttons.
    func compose(_ y: CGFloat, _ width: CGFloat, _ hint: String, least: CGFloat = 40) {
      field.font = .systemFont(ofSize: 14.5)
      field.placeholderAttributedString = NSAttributedString(string: hint, attributes: [.foregroundColor: Ink.second, .font: field.font!])
      let right: CGFloat = written ? 74 : 42, words = fieldHeight(width - 28 - 14 - right, most: 130), tall = max(least, words + 20)
      box.layer?.cornerRadius = min(20, tall / 2)
      put(box, 14, y, width - 28, tall)
      put(field, 28, y + ((tall - words) / 2).rounded(), width - 28 - 14 - right, words)
      mic.kind = listening ? .wave : .microphone
      put(mic, width - 14 - (written ? 64 : 32), y + tall - least / 2 - 11)
      if written { put(send, width - 14 - 34, y + tall - least / 2 - 14) }
    }
    let wide = min(notch.strip.width, notch.display.width - 24)

    if paged {
      scene.back = !panel.setup && panel.page != .home
      scene.words = panel.setup ? "Set up Glide" : panel.page.name
      scene.sign = listening ? .wave : panel.news.isEmpty ? .rest : .news
      scene.rail = panel.setup ? 0 : Rail.height
      if !panel.setup && panel.page == .home {
        compose(8, Notch.open, listening ? "Listening…" : "Ask or tell Glide…", least: 44)
        scene.cover = CGSize(width: Notch.open, height: high + 6)
        if panel.composer != high + 6 { panel.composer = high + 6 }
      }
      scene.body = panel.height
    } else {
      switch state {
      case .resting where !open:
        scene.sign = listening ? .wave : panel.news.isEmpty ? .rest : .news
      case .resting, .listening:
        scene.wide = true
        if written {
          scene.words = "Glide"
          compose(6, wide, "Ask or tell Glide…")
          scene.row = CGSize(width: wide, height: high + 14)
        } else {
          // The words as they come, the last lines of them.
          scene.words = listening ? (holding ? "Let go to send" : "Listening") : "Glide"
          field.font = .systemFont(ofSize: 15.5, weight: .medium)
          field.placeholderAttributedString = nil
          let words = fieldHeight(wide - 2 * side, most: 8 * 19.5)
          put(field, side, 5, wide - 2 * side, words)
          if !field.stringValue.isEmpty {
            var y = words + 5
            if !did.isEmpty {
              line.stringValue = "✓ " + did
              let done = size(line, wide - 2 * side)
              put(line, side, y + 6, wide - 2 * side, done.height)
              y += 6 + done.height
            }
            scene.row = CGSize(width: wide, height: y + 15)
          }
        }
        scene.sign = listening ? .wave : .rest
      case .running where pointing && !listening && !written && !detail:
        scene.sign = .dots
      case .running, .asking:
        scene.wide = true
        scene.words = state == .asking ? "Your OK?" : "Working"
        scene.sign = state == .asking ? .ask : .dots
        let words = size(line, wide - 2 * side - 34)
        let tall = max(24, words.height)
        put(line, side, 5 + (tall - words.height) / 2, wide - 2 * side - 34, words.height)
        put(stop, wide - side - 6 - 12, 5)
        var y = 5 + tall
        if listening || written || detail { compose(y + 9, wide, listening ? "Listening…" : "Change or add something"); y = high }
        scene.row = CGSize(width: wide, height: y + 13)
      case .question:
        scene.wide = true
        scene.words = "Question"
        scene.sign = listening ? .wave : .ask
        let width = max(wide, 404), words = size(question, width - 2 * side)
        put(question, side, 8, width - 2 * side, words.height)
        var x = side + 2, y = 8 + words.height + 12
        for choice in choices {
          if x > side + 2 && x + choice.frame.width > width - side { x = side + 2; y += 37 }
          put(choice, x, y)
          x += choice.frame.width + 8
        }
        if !choices.isEmpty { y += 30 + 12 }
        compose(y, width, listening ? "Listening…" : choices.isEmpty ? "Your answer" : "Or say it your way")
        scene.row = CGSize(width: width, height: high + 14)
      case .update where choices.isEmpty:
        scene.wide = true
        scene.words = "Updating"
        scene.sign = .dots
        let words = size(line, wide - 2 * side)
        put(line, side, 6, wide - 2 * side, words.height)
        scene.row = CGSize(width: wide, height: words.height + 21)
      case .update, .suggest:
        scene.wide = true
        scene.words = "Glide"
        scene.sign = state == .update ? .news : .ask
        let width = max(wide, 392), words = size(question, width - 2 * side), rest = size(more, width - 2 * side)
        put(question, side, 8, width - 2 * side, words.height)
        put(more, side, 8 + words.height + 4, width - 2 * side, rest.height)
        var x = side + 2
        for choice in choices { put(choice, x, 8 + words.height + 4 + rest.height + 13); x += choice.frame.width + 8 }
        scene.row = CGSize(width: width, height: high + 16)
      case .hint:
        scene.wide = true
        scene.words = "Glide"
        if listening { scene.sign = .wave }
        let name = Shortcut.shared.name.isEmpty ? Settings.chord.action : Shortcut.shared.spare ? "Press \(Chord.spare.name)" : Settings.chord.action
        line.stringValue = mode.isEmpty ? "Rest the mouse here, or \(name.prefix(1).lowercased() + name.dropFirst())." : mode
        let words = size(line, wide - 2 * side)
        put(line, side, 6, wide - 2 * side, words.height)
        scene.row = CGSize(width: wide, height: words.height + 22)
      case .finished:
        scene.wide = true
        scene.words = problem ? (task.isEmpty ? "Problem" : "Not done") : done
        scene.sign = problem ? .problem : listening ? .wave : done == "Stopped" ? .rest : .tick
        learnedSeen = !learnedNow.isEmpty
        var y: CGFloat = 5
        let plain = ["done", "done.", "stopped", "stopped.", "answered"].contains(line.stringValue.lowercased())
        if !pointing && !line.stringValue.isEmpty && !plain {
          let words = size(line, wide - 2 * side)
          put(line, side, y, wide - 2 * side, words.height)
          y += words.height + 10
        }
        if problem && showsFix { put(fix, side + 2, y + 2); y += 30 + 12 }
        if !learnedNow.isEmpty {
          learned.stringValue = "Learned " + learnedNow.map { "“\($0)”" }.joined(separator: ", ")
          learned.sizeToFit()
          let width = min(learned.frame.width, wide - 2 * side - undo.frame.width - 10)
          put(learned, side, y + (24 - learned.frame.height) / 2, width)
          put(undo, side + width + 10, y)
          y += 24 + 10
        }
        if y > 5 { scene.row = CGSize(width: wide, height: y + 5) }
      }
    }
    for view in [box, line, question, more, field, mic, send, stop, fix, learned, undo] + choices as [NSView] where view.isHidden != !shown.contains(view) {
      view.isHidden = !shown.contains(view)
      if !view.isHidden && !calm {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.2
        view.layer?.add(fade, forKey: "in")
      }
    }
    field.alphaValue = 1
    island.show(scene)
  }
  private var done: String { ["stopped", "stopped."].contains(line.stringValue.lowercased()) ? "Stopped" : line.stringValue == "Answered" ? "Answered" : "Done" }

  // New words slide in over the old ones.
  private func say(_ text: String) {
    guard line.stringValue != text else { return }
    if !line.stringValue.isEmpty && !text.isEmpty && !calm && !line.isHidden {
      let change = CATransition()
      change.type = .push
      change.subtype = .fromTop
      change.duration = 0.22
      change.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
      line.layer?.add(change, forKey: "change")
    }
    line.stringValue = text
  }

  private func loud(_ level: Float) { island.sign.hear(level); mic.hear(level); buddy.hear(level) }

  // ── The shortcut ──

  // Pressed once it opens and listens, or stops. While something is being done it
  // only switches the microphone, so asking for a change never stops the work.
  private var called = Date.distantPast, pressedAt = Date.distantPast
  func shortcut() {
    guard !closed, !update.busy else { return }
    if paged && (panel.setup ? panel.steps.step == .shortcut : panel.page == .shortcut) { panel.pressed = true; panel.onHeight(); return }
    guard ready() else { return }
    // Twice in a row switches voice mode.
    let twice = Date().timeIntervalSince(pressedAt) < 0.45
    pressedAt = twice ? .distantPast : Date()
    called = Date()
    firstWord = true
    if Voice.shared.talks { Voice.shared.hush() } // a press also means: I have heard enough
    if twice && !working { voiceMode(!Settings.talk); return }
    // In voice mode it hears you already: a press says that the next words are for Glide.
    if Settings.talk && ears.on && !written {
      if !field.stringValue.isEmpty && state != .running { sendSpoken(); return }
      if [.finished, .hint, .update, .suggest].contains(state) { settleDown() }
      captions.dismiss()
      attend(true)
      guard !working else { return }
      open = true
      arrange()
      foldLater(8)
      return
    }
    // It still listens after a task, but a press then means "listen", not "go away".
    if ears.on && state == .finished && !written {
      settleDown()
      captions.dismiss()
      open = true
      arrange()
      watchSilence()
      return
    }
    if ears.on || ears.starting || opening {
      // Something was said and not sent yet: the press ends the sentence.
      if !written && !field.stringValue.isEmpty && state != .running { sendSpoken(); return }
      working ? talk(false) : putAway()
      return
    }
    if working { talk(true); return }
    if [.finished, .hint, .update, .suggest].contains(state) { settleDown() }
    fold?.invalidate()
    captions.dismiss()
    open = true
    island.panel.mayType = true
    talk(true)
    arrange()
    write()
    if testing == nil { engine.prime() }
  }

  // Held down: talk, and let go to send. The keyboard stays in the app you are in.
  func hold(_ on: Bool) {
    guard !closed, !update.busy else { return }
    if on {
      if paged && (panel.setup ? panel.steps.step == .shortcut : panel.page == .shortcut) { panel.pressed = true; panel.onHeight(); return }
      guard ready() else { return }
      if Voice.shared.talks { Voice.shared.hush() }
      if paged { shut() }
      if [.finished, .hint, .update, .suggest].contains(state) { settleDown() }
      fold?.invalidate()
      captions.dismiss()
      holding = true
      called = Date()
      firstWord = true
      open = true
      if !written { field.stringValue = ""; spoken = ""; kept = "" }
      if Settings.talk { attend(true) }
      talk(true)
      arrange()
    } else if holding { holding = false; sendSpoken() }
  }
  // It was no holding after all: another key was pressed.
  func dropHold() { guard holding else { return }; holding = false; working ? talk(false) : putAway() }

  // What was said so far is the task. The recogniser gets a moment for its final words.
  private func sendSpoken() {
    let session = ears.wanted, before = field.stringValue
    guard ears.on else { talk(false); if !working { putAway() }; return }
    Task { @MainActor in
      let last = await ears.settle(), fixed = Words.shared.fix(last, names: Names.known)
      guard !closed, session == ears.wanted, !written else { return }
      let words = (fixed.isEmpty ? before : kept + fixed).trimmingCharacters(in: .whitespacesAndNewlines)
      ears.stop()
      kept = ""
      guard words.contains(where: { $0.isLetter || $0.isNumber }) else { engine.send(["type": "quiet"]); working ? arrange() : putAway(); return }
      aloud = words
      field.stringValue = words
      spoken = words
      if !spokenTask.isEmpty { learn(Words.shared.learn(from: words, after: spokenTask)) }
      sendTask(words, later: false)
      arrange()
    }
  }

  private func ready() -> Bool {
    guard Settings.welcomed || testing != nil else { setUp(); return false }
    guard !Settings.model.isEmpty || testing != nil else { setUp(.tool); return false }
    return true
  }

  // Opens the line to write in.
  func show(typing: Bool) {
    guard ready() else { return }
    show()
    if typing { write(); if testing == nil { engine.prime() } }
    if Settings.talk && Ears.canResume { talk(true) }
  }

  private func putAway() {
    talk(false)
    halt()
    clear()
    giveKeysBack()
  }

  // Everything is over: the notch closes and the pointer comes back.
  private func clear() {
    Voice.shared.hush()
    if !Settings.talk { talk(false) } // opened with the shortcut, it closes with it
    settleDown()
    field.stringValue = ""
    written = false
    open = false
    arrange()
    buddy.back()
    if let next = later { later = nil; suggest(next.id, next.name, next.why) }
  }
  private func settleDown() {
    fold?.invalidate()
    if state != .resting && !paged { island.fade() }
    kept = ""
    line.stringValue = ""
    pointing = false
    problem = false
    detail = false
    learnedNow = []
    mode = ""
    task = ""
    suggestion = nil
    ask("", [])
    if state != .resting { state = .resting }
  }

  // ── A new Glide ──

  private func offer() {
    guard let new = update.found, !update.busy else { return }
    fold?.invalidate()
    talk(false)
    if paged { shut() }
    settleDown()
    open = false
    state = .update
    more.stringValue = "You have \(Update.version). Your settings and permissions stay."
    ask("Glide \(new.version) is ready", ["Update", "Not now"])
    choices[0].press = { [weak self] in self?.renew() }
    choices[1].press = { [weak self] in self?.clear() }
    arrange()
  }

  private func renew() {
    guard !update.busy else { return }
    if paged { shut() }
    fold?.invalidate()
    talk(false)
    open = false
    ask("", [])
    state = .update
    update.install({ [weak self] step in self?.panel.updating = step; self?.say(step); self?.arrange() }, failed: { [weak self] why in
      self?.panel.updating = ""
      self?.panel.news = ""
      self?.tell(why)
    })
  }

  // ── Connecting an app ──

  private func suggest(_ id: String, _ name: String, _ why: String) {
    guard !Settings.never.contains(id) else { return }
    guard state == .resting || state == .finished, !paged, !open || !ears.on, !written else { later = (id, name, why); return }
    settleDown()
    open = false
    suggestion = (id, name)
    state = .suggest
    more.stringValue = why.isEmpty ? "Glide can then work with it directly." : why
    ask("Connect \(name)?", ["Connect", "Not now", "Never for this app"])
    choices[0].press = { [weak self] in
      guard let self else { return }
      self.panel.links.set(id, true)
      self.clear()
      self.show(.connections)
    }
    choices[1].press = { [weak self] in self?.clear() }
    choices[2].press = { [weak self] in if testing == nil { Settings.never.append(id) }; self?.clear() }
    arrange()
    foldLater(25)
  }

  // ── The keyboard ──

  // It comes to the notch. What is in the line already stays.
  private func write() {
    guard testing == nil, !field.isHidden else { return }
    island.panel.mayType = true
    island.panel.makeKey()
    guard field.currentEditor() == nil else { return }
    island.panel.makeFirstResponder(field)
    if let editor = field.currentEditor() as? NSTextView { editor.insertionPointColor = .white }
    toEnd()
  }
  private func toEnd() { field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0) }

  // The app underneath gets the keyboard back, so what Glide types lands there.
  private func giveKeysBack() {
    let window = island.panel
    window.mayType = false
    if window.firstResponder !== window { window.makeFirstResponder(nil) }
    guard window.isKeyWindow else { return }
    window.orderOut(nil)
    window.orderFrontRegardless()
  }

  // ── Typing ──

  // What is in the line was typed. Nothing that is heard may replace it.
  private var written = false
  private var spoken = "" // the words in the line that came from the microphone
  private var kept = ""   // sentences before this one that belong to the same task

  func controlTextDidChange(_ note: Notification) {
    // One sign that slips in with the shortcut (Option+Space types one) is no
    // writing: it would switch the microphone off.
    if Date().timeIntervalSince(called) < 0.5, field.stringValue.count == 1, field.stringValue.first?.isLetter == false { field.stringValue = ""; return }
    byHover = false
    // With the first letter the microphone goes off: a voice in the room or a
    // video must not take the line, or the keyboard, from somebody who types.
    if ears.on || ears.starting || opening {
      opening = false
      ears.stop()
      kept = ""
      engine.send(["type": "typing"])
      silence?.invalidate()
      // A new word begins something new. A space goes on after what was said,
      // and a change in the middle corrects it.
      let now = field.stringValue
      if !spoken.isEmpty, now.hasPrefix(spoken), let next = now.dropFirst(spoken.count).first, next.isLetter || next.isNumber {
        field.stringValue = String(now.dropFirst(spoken.count))
        toEnd()
        spoken = ""
      }
    }
    let writing = !field.stringValue.isEmpty
    if !writing { spoken = "" }
    written = writing
    arrange()
    if state == .question { return }
    if state == .running || state == .asking {
      if writing != composing { composing = writing; engine.send(["type": "compose", "on": writing]) }
    } else if writing { fold?.invalidate(); engine.send(["type": "prepare"]) }
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
    switch command {
    case #selector(NSResponder.insertNewline(_:)): submit(later: false)
    case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): submit(later: true)
    case #selector(NSResponder.cancelOperation(_:)):
      if !field.stringValue.isEmpty {
        field.stringValue = ""
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        if Settings.talk && Ears.canResume { talk(true) }
      } else if paged { shut() } else if state == .resting || state == .finished { putAway() } else { halt() }
    default: return false
    }
    return true
  }

  private func submit(later: Bool) {
    let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    if !spoken.isEmpty { learn(Words.shared.learn(heard: spoken, corrected: text)) } else if !spokenTask.isEmpty { learn(Words.shared.learn(from: text, after: spokenTask)) }
    sendTask(text, later: later)
  }

  private func sendTask(_ text: String, later: Bool) {
    spoken = ""
    field.stringValue = ""
    written = false
    composing = false
    if paged { shut() } else { giveKeysBack() }
    if state == .resting { task = text; captions.dismiss(); state = .running; say(text); open = false; arrange() }
    engine.send(["type": "submit", "text": text, "later": later])
    if Settings.talk && Ears.canResume { talk(true) }
  }

  private func forget() { if learnedSeen { learnedNow = []; learnedSeen = false } } // that was about the task before
  private func learn(_ words: [String]) { forget(); if Settings.learns { learnedNow += words } else { Words.shared.undo(words) } }

  // Something was learned after the work: say so, with a way back.
  private func tell(learned words: [String]) {
    guard state == .resting || state == .finished, !written, !paged else { learnedNow += words; return }
    fold?.invalidate()
    if state == .resting { line.stringValue = ""; problem = false }
    learnedNow = words
    state = .finished
    arrange()
    foldLater(7)
  }

  private func halt() {
    Voice.shared.hush()
    if engine.waitingForAccess || (state != .resting && state != .finished) { engine.send(["type": "stop"]) }
  }

  // ── Talking back ──

  private var speaking = false // somebody talks right now
  private var trouble = "", told: Set<String> = []
  private func note(_ why: String) { if told.insert(why).inserted { trouble = why } }

  // What was said aloud is answered aloud, unless somebody already goes on talking or writing.
  private var shouldSpeak: Bool { !Settings.voice.isEmpty && !spokenTask.isEmpty && !speaking && !written && field.stringValue.isEmpty }
  private func answer(_ text: String) { if shouldSpeak { Voice.shared.say(text) } }

  private var streaming = false, startedSpeech = false
  private func resetAnswer() {
    if startedSpeech { Voice.shared.hush() }
    startedSpeech = false
    streaming = false
    captions.dismiss()
  }

  private func previewAnswer(_ text: String) {
    guard !text.isEmpty else { resetAnswer(); return }
    guard state == .running, !closed else { return }
    streaming = captions.show(text, more: streaming, ended: false)
    if !startedSpeech, shouldSpeak, let first = Voice.firstSentence(text) {
      startedSpeech = true
      Voice.shared.startAnswer(first)
    }
  }

  // ── Talking ──

  private func toggleTalk() {
    byHover = false
    if Settings.talk { voiceMode(false) } else { talk(!ears.on) }
  }

  // Voice mode: the microphone stays on, and what is meant for Glide goes off at
  // the next pause. What people say to each other is neither shown nor sent.
  private func voiceMode(_ on: Bool) {
    Settings.talk = on
    panel.talk = on
    notMine()
    journal("voice mode \(on ? "on" : "off")")
    if on { talk(true) } else { talk(false) }
    watchSilence()
    if paged || working || written { arrange(); return }
    fold?.invalidate()
    settleDown()
    field.stringValue = ""
    spoken = ""
    open = false
    mode = on ? "Voice mode is on. Just say what you want." : "Voice mode is off. \(Shortcut.shared.spare ? "Press " + Chord.spare.name : Settings.chord.action) to talk."
    state = .hint
    arrange()
    foldLater(on ? 5 : 3)
  }
  private var mode = ""      // what the notch says about it
  private var mine = false   // this sentence is for Glide
  private var overheard = "" // the words so far of one that may not be
  private var aside: Bool { Settings.talk && !mine && !holding && state != .question }
  private func notMine() { mine = false; overheard = "" }
  // The next words are for Glide, whatever they are.
  private func attend(_ on: Bool) { mine = on; engine.send(["type": "attend", "on": on]) }

  private func talk(_ on: Bool) {
    if !on {
      opening = false
      let was = ears.on
      ears.stop() // also while macOS still asks for the microphone
      kept = ""
      notMine()
      guard was else { return }
      engine.send(["type": "quiet"])
      if !written { field.stringValue = "" }
      arrange()
      return
    }
    guard !ears.on, !ears.starting, !opening, testing == nil || ProcessInfo.processInfo.environment["GLIDE_SOUND_FILE"] != nil else { return }
    opening = true
    Task { @MainActor in
      guard !closed, opening else { return }
      do { try await ears.start(); opening = false } catch {
        opening = false
        guard !closed else { return }
        holding = false
        // A task that runs goes on: only the notch says it.
        if working { say(error.localizedDescription); arrange(); return }
        if paged { shut() }
        problem = true; state = .finished; open = false; say(error.localizedDescription); arrange(); foldLater(12)
      }
    }
  }

  private func voice(_ on: Bool) {
    speaking = on
    guard ears.on else { return }
    if on && !field.stringValue.isEmpty { fold?.invalidate() }
    watchSilence()
    // Held down, only letting go ends the sentence, not a pause.
    let always = Settings.talk && !holding
    if !holding || on { engine.send(["type": "voice", "on": on, "always": always]) }
    guard always, on, aside else { return }
    // Not on this thread: with many apps open the answer can take a moment.
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard let other = Recording.others().first else { return }
      DispatchQueue.main.async {
        guard let self, self.ears.on, self.aside else { return }
        journal("voice mode: \(other) has the microphone, so only Glide's name counts")
        self.engine.send(["type": "busy"])
      }
    }
  }

  // The sentence so far, with your names put right.
  private var firstWord = false, began = Date.distantPast
  private func since(_ date: Date) -> Int { Int(min(Date().timeIntervalSince(date), 9999) * 1000) }
  private func heard(_ text: String) {
    guard ears.on else { return }
    if firstWord && !text.isEmpty { firstWord = false; journal("listening: first word \(since(called)) ms after it was called") }
    let sentence = Words.shared.fix(text, names: Names.known)
    if aside { overheard = sentence } else { show(words: kept + sentence) }
    engine.send(["type": "words", "text": sentence])
  }
  private func show(words: String) {
    if written { guard field.stringValue.isEmpty else { return }; written = false } // somebody typed: that stays
    if !words.isEmpty { fold?.invalidate(); captions.dismiss(); if state == .resting && !paged { open = true } }
    // Whatever is shown there makes room for what somebody says.
    if [.finished, .hint, .update, .suggest].contains(state) && !words.isEmpty { settleDown(); open = !paged; buddy.back() }
    field.stringValue = words
    spoken = words
    toEnd()
    arrange()
  }

  // Quiet for long enough: the sentence gets its final words.
  private func closeSentence() {
    guard !holding else { return }
    let session = ears.wanted, before = spoken
    Task { @MainActor in
      guard !closed, session == ears.wanted else { return }
      let text = await ears.settle(), words = Words.shared.fix(text, names: Names.known)
      guard !closed, session == ears.wanted, ears.on, !written else { return }
      if !aside && !words.isEmpty && spoken == before { field.stringValue = kept + words; spoken = kept + words; toEnd(); arrange() }
      if !aside && !spokenTask.isEmpty { learn(Words.shared.learn(from: words, after: spokenTask)) }
      kept = ""
      engine.send(["type": "settled", "text": words])
    }
  }

  // Opened with the shortcut, the microphone does not stay on by itself.
  private func watchSilence() {
    silence?.invalidate()
    silence = nil
    guard ears.on, !Settings.talk, !working, !holding else { return }
    silence = Timer.scheduledTimer(withTimeInterval: Companion.patience, repeats: false) { [weak self] _ in
      guard let self, self.ears.on, !Settings.talk, !self.working else { return }
      self.field.stringValue.isEmpty && !self.paged ? self.putAway() : self.talk(false)
    }
  }

  // ── What the engine says ──

  func receive(_ message: [String: Any]) {
    let text = message["text"] as? String ?? ""
    switch message["type"] as? String ?? "" {
    case "cursor":
      guard let x = message["x"] as? Double, let y = message["y"] as? Double else { break }
      let to = Displays.here(x, y)
      // It shows you something: the marks do the talking, and the pointer stays there.
      if let ms = message["fly"] as? Double { if !pointing { pointing = true; arrange() }; buddy.go(to: to, fly: ms, label: message["label"] as? String ?? ""); break }
      if pointing { pointing = false; arrange() }
      buddy.go(to: to, press: message["press"] as? Bool == true)
    case "marks": // they are gone: the user clicked, scrolled, or the time is over
      if pointing { pointing = false; if state == .finished { clear() } else { buddy.back(); arrange() } }
    case "kept":
      guard !holding else { break }
      kept = text.isEmpty ? "" : text + " "
      if !written && !spoken.isEmpty && !spoken.hasPrefix(text) {
        spoken = kept + spoken
        field.stringValue = spoken
        toEnd()
        arrange()
      } // you went on talking: the next sentence belongs to this one
    case "checked": withAnimation(.quick) { panel.choice.checking = false; panel.choice.check = (message["ok"] as? Bool == true, text) }
    case "clear":
      notMine()
      if !written { field.stringValue = ""; spoken = ""; if Settings.talk && state == .resting && !paged { open = false }; arrange() }
    case "meant": // a sentence that turned out to be for Glide
      mine = true
      if !overheard.isEmpty { show(words: kept + overheard); overheard = "" }
    case "voice_mode": voiceMode(message["on"] as? Bool == true)
    case "settle": closeSentence()
    case "found":
      Settings.found(message["tools"] as? [[String: Any]] ?? [])
      let choice = panel.choice
      withAnimation(.quick) {
        choice.searching = false
        choice.tools = Settings.tools
        if Settings.model.isEmpty { if choice.tool.isEmpty, let first = Settings.tools.first { choice.tool = first.id } } else { choice.fill() }
      }
    case "gone":
      panel.choice.searching = false
      if panel.choice.checking { panel.choice.checking = false; panel.choice.check = (false, "It did not answer. Try again.") }
    case "connections": panel.links.take(message)
    case "suggest_connect": if let id = message["id"] as? String, !id.isEmpty { suggest(id, message["name"] as? String ?? id.capitalized, message["why"] as? String ?? "") }
    case "answer": previewAnswer(text)
    case "state": change(message, text)
    case "step" where message["done"] as? Bool == true && [.resting, .listening].contains(state): // done already, and you are still talking
      did = text
      journal("while talking: a step is done \(since(called)) ms after the call")
      arrange()
    case "step": if state == .asking { state = .running }; say(text); arrange()
    case "said": if state == .asking { state = .running }; say(text); arrange()
    case "tasks":
      let waiting = message["waiting"] as? [String] ?? []
      if let next = waiting.first, state == .running { say("Next: \(next)" + (waiting.count > 1 ? ", and \(waiting.count - 1) more" : "")); arrange() }
    default: break
    }
  }

  private var showsFix = false

  private var did = "" // what the hands have done while the sentence goes on
  private func change(_ message: [String: Any], _ text: String) {
    switch message["state"] as? String ?? "" {
    case "running" where message["task"] != nil || !working: began = Date(); journal("task: begins \(since(called)) ms after the call")
    case "finished": journal("task: \(message["outcome"] as? String ?? "") after \(since(began)) ms, \(message["actions"] as? Int ?? 0) actions")
    default: break
    }
    if message["state"] as? String != "listening" { did = ""; notMine() }
    fold?.invalidate()
    problem = false
    if !paged && !(state == .listening && message["state"] as? String == "listening") { island.fade() }
    if ["running", "listening"].contains(message["state"] as? String ?? "") { forget() }
    if paged && !panel.setup && ["running", "question", "asking"].contains(message["state"] as? String ?? "") { shut() }
    switch message["state"] as? String ?? "" {
    case "listening":
      resetAnswer()
      task = ""
      line.stringValue = ""
      open = true
      state = .listening // the keyboard stays here: maybe it was a video that talked, and somebody wants to type
    case "running":
      resetAnswer()
      if let new = message["task"] as? String { task = new; spokenTask = message["spoken"] as? Bool == true || (!aloud.isEmpty && new == aloud) ? new : ""; aloud = ""; line.stringValue = new }
      if let new = message["change"] as? String { say("Changed: \(new)") }
      if let new = message["answer"] as? String { say(new) }
      ask("", [])
      if !written { field.stringValue = ""; spoken = ""; giveKeysBack() }
      if !ears.on { open = false }
      state = .running
    case "question":
      if !written { field.stringValue = "" }
      pointing = false
      let picks = message["choices"] as? [String] ?? []
      ask(text, picks)
      state = .question
      answer(picks.isEmpty ? text : text + " " + picks.joined(separator: ", or ") + "?")
      // What was asked for aloud can be answered aloud. Otherwise nothing is typed
      // until there is an answer, so the keyboard can come here.
      if !ears.on { spokenTask.isEmpty ? DispatchQueue.main.async { self.write() } : talk(true) }
    case "asking":
      state = .asking
      say(text)
      if !spokenTask.isEmpty && !ears.on { talk(true) }
      answer(text)
    case "setup":
      state = .resting
      open = false
      setUp(.tool)
      return
    default: finished(message, text); return
    }
    arrange()
  }

  private func finished(_ message: [String: Any], _ text: String) {
    ask("", [])
    let outcome = message["outcome"] as? String, done = outcome == "done", stopped = outcome == "stopped"
    showsFix = Companion.permission(message["code"] as? String ?? "", text)
    problem = !done && !stopped
    if !done && streaming { resetAnswer() }
    if startedSpeech {
      if shouldSpeak && done { Voice.shared.finishAnswer(text) } else { Voice.shared.hush() }
      startedSpeech = false
    } else if !stopped { answer(text.isEmpty ? "Done." : text) }
    let marks = message["marks"] as? Double ?? 0
    var separate = done && marks <= 0 && Notch.isAnswer(task: task, text: text, actions: message["actions"] as? Int)
    if separate { separate = captions.show(text, more: streaming, ended: true) } else if streaming { captions.dismiss() }
    streaming = false
    if !task.isEmpty { panel.add(Recent(task: task, text: text, end: separate ? .answered : done ? .done : stopped ? .stopped : .failed, at: Date())) }
    say((separate ? "Answered" : text.isEmpty ? done ? "Done" : "Stopped" : text) + (trouble.isEmpty ? "" : "\n\n" + trouble))
    let extra = trouble.isEmpty ? 0.0 : 6
    trouble = ""
    composing = false
    detail = false
    if marks <= 0 { pointing = false; buddy.back() }
    // Somebody is writing or saying the next thing: the line stays, and that is all.
    if written || holding || (paged && !panel.setup) { state = .resting; open = written || holding; arrange(); return }
    open = false
    state = .finished
    if done, let typed = message["typed"] as? [String], !spokenTask.isEmpty, Settings.learns { watcher.watch(typed: typed, heard: spokenTask) }
    // After something you said it listens a little longer, for the next thing.
    let read = separate || text.isEmpty ? 2.4 : min(16, 2.6 + Double(text.count) * 0.05)
    foldLater(marks > 0 ? marks / 1000 + 1 : showsFix ? 60 : max(ears.on ? 10 : 0, read + (learnedNow.isEmpty ? 0 : 4) + (done || stopped ? 0 : 4)) + extra)
    arrange()
  }

  private func foldLater(_ seconds: Double) {
    fold?.invalidate()
    fold = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
      guard let self, !self.written, !self.paged else { return }
      if Voice.shared.talks { self.foldLater(2); return }
      // Somebody is reading it.
      if testing == nil && self.island.contains(NSEvent.mouseLocation) { self.foldLater(2); return }
      Settings.talk && self.ears.on ? self.backToListening() : self.clear()
    }
  }
  private func backToListening() { settleDown(); if mine { attend(false) }; open = false; arrange(); buddy.back() }

  private func ask(_ text: String, _ answers: [String]) {
    question.stringValue = text
    choices.forEach { $0.removeFromSuperview() }
    choices = answers.enumerated().map { index, answer in
      let choice = Pill(answer, strong: index == 0)
      choice.isHidden = true
      choice.wantsLayer = true
      choice.press = { [weak self] in self?.giveKeysBack(); self?.engine.send(["type": "submit", "text": answer, "later": false]) }
      island.sheet.addSubview(choice)
      return choice
    }
  }

  private static func permission(_ code: String, _ text: String) -> Bool { code == "accessibility" || text.contains("Screen Recording") || text.contains("screen stream") }

  // ── Menu ──

  func fill(_ menu: NSMenu) {
    menu.removeAllItems()
    let add = { (title: String, action: Selector, on: Bool) in let item = menu.addItem(withTitle: title, action: action, keyEquivalent: ""); item.target = self; item.state = on ? .on : .off }
    add("Open Glide", #selector(menuOpenPanel), false)
    if Update.ready && update.waits { add("Update to Glide \(update.found?.version ?? "")…", #selector(menuUpdate), false) }
    menu.addItem(.separator())
    add("Pointer Follows My Mouse", #selector(menuFollow), Settings.follows)
    add("Voice Mode", #selector(menuTalkItem), Settings.talk)
    menu.addItem(.separator())
    add(Shortcut.quitTitle, #selector(menuQuit), false)
    if Shortcut.works { add("Quit Glide Completely", #selector(menuExit), false) }
  }
  private func menu(_ event: NSEvent) {
    let menu = NSMenu()
    fill(menu)
    NSMenu.popUpContextMenu(menu, with: event, for: island)
  }
  @objc private func menuOpenPanel() { byHover = false; show() }
  @objc private func menuUpdate() { offer() }
  @objc private func menuFollow() { Settings.follows.toggle(); buddy.settle() }
  @objc private func menuTalkItem() { voiceMode(!Settings.talk) }
  @objc private func menuQuit() { onClose() }
  @objc private func menuExit() { NSApp.terminate(nil) }
  func openSettings() { byHover = false; show(.ai) }

  // ── Starting and leaving ──

  // Without these nothing works, the shortcut included, so it is said at once and
  // stays until it is done, not only when a task has already failed.
  private func lookForPermissions() {
    guard testing == nil, Settings.welcomed else { return }
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let control = AXIsProcessTrusted(), screen = Access.screen(), fine = control && screen
      journal("permissions: accessibility \(control), screen \(screen), microphone \(Access.microphoneAllowed)")
      DispatchQueue.main.async { if !fine, let self, !self.closed, !self.working, !self.panel.setup { self.setUp(.permissions, again: .missing) } }
    }
  }

  func start(_ reason: GlideSession.Open) {
    panel.room = island.notch.room
    island.present()
    watchMouse()
    buddy.settle()
    // Right after login macOS may not know the camera yet. The shape is at the top edge
    // either way, and takes its real size as soon as that is known.
    if testing == nil && !island.notch.attached { for wait in [0.4, 1.5, 4] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in if let self, !self.closed, !self.paged { self.displaysChanged() } } } }
    ears.getReady()
    watch(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification) { [weak self] in
      DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if let self, !self.closed { self.ears.getReady(fresh: true) } }
    }
    watch(.default, .languageChanged) { [weak self] in self?.ears.getReady() }
    update.start()
    Update.firstSigned { [weak self] cleared in cleared ? self?.setUp(.permissions, again: .updated) : self?.lookForPermissions() }
    guard Settings.welcomed || testing != nil else { setUp(); return }
    if Settings.model.isEmpty && testing == nil { setUp(.tool); return }
    switch reason {
    case .shortcut: shortcut()
    case .hold: hold(true)
    case .reopen: show(typing: true)
    case .launch:
      if Settings.talk && Ears.canResume { talk(true) }
      if testing == nil { DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in self?.hint() } }
    }
  }

  func tell(_ text: String) { say(text); problem = true; showsFix = false; state = .finished; open = false; arrange(); foldLater(12) }

  func quit() {
    guard !closed else { return }
    closed = true
    engine.onMessage = { _ in }
    ears.close(for: true)
    engine.stop()
    Voice.shared.hush()
    watcher.stop()
    update.stop()
    panel.access.watch(false)
    panel.keys.record(false)
    if panel.setup { panel.steps.leave() }
    for timer in [fold, silence, dwell, leave, letGo] { timer?.invalidate() }
    observers.forEach { $0.0.removeObserver($0.1) }
    monitors.forEach(NSEvent.removeMonitor)
    monitors = []
    Shortcut.shared.typed = {}
    captions.close()
    buddy.close()
    island.close()
  }

  // Tests: a scene, without a model or a microphone.
  private var pretend = false
  func stage(_ message: [String: Any]) {
    if let text = message["hear"] as? String { // as if somebody were talking
      pretend = true
      if [.finished, .hint, .update, .suggest].contains(state) { settleDown() }
      if !paged && !working { open = true }
      field.stringValue = text
      arrange()
      for (index, level) in [0.2, 0.7, 0.45, 0.9, 0.55, 0.3].enumerated() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(index)) { self.loud(Float(level)) } }
      return
    }
    if let page = (message["page"] as? String).flatMap(Panel.Page.init(rawValue:)) { show(page); return }
    if let step = (message["setup"] as? Int).flatMap(SetupState.Step.init(rawValue:)) { setUp(step, again: message["again"] as? String == "updated" ? .updated : message["again"] != nil ? .missing : .no); return }
    if let on = message["detail"] as? Bool { detail = on; arrange(); return }
    if message["shut"] != nil { shut(); return }
    if message["hint"] != nil { hint(); return }
    if let on = message["voice mode"] as? Bool { voiceMode(on); return }
    if message["lean"] != nil { island.lean(true); return }
    if message["unfold"] != nil { panel.opened = panel.recents.first?.id; return }
    if message["pressed"] != nil { panel.pressed = true; return }
    if let on = message["hover"] as? Bool { captions.hover(on); return }
    if message["pin"] != nil { captions.pin(); return }
    if let look = message["look"] as? [String: Any] {
      if let shape = (look["shape"] as? String).flatMap(Shape.init(rawValue:)) { Settings.shape = shape }
      if let tint = (look["tint"] as? String).flatMap(Tint.init(hex:)) { Settings.tint = tint }
      if let small = look["small"] as? Bool { Settings.small = small }
      if let follows = look["follows"] as? Bool { Settings.follows = follows; buddy.settle() }
      panel.onLook()
      return
    }
    if let all = message["recents"] as? [[String: Any]] {
      let ends: [String: Recent.End] = ["done": .done, "answered": .answered, "stopped": .stopped, "failed": .failed]
      panel.recents = all.map { Recent(task: $0["task"] as? String ?? "", text: $0["text"] as? String ?? "", end: ends[$0["end"] as? String ?? ""] ?? .done, at: Date(timeIntervalSince1970: 1_797_000_000 - 700 * Double(panel.recents.count))) }
      return
    }
    if let at = message["hand"] as? [Double], at.count == 2 { mouseMoved(to: CGPoint(x: at[0], y: at[1])); return } // the whole way of a movement
    if message["elsewhere"] != nil { if paged && !panel.setup { shut() }; return }
    if message["state?"] != nil { FileHandle.standardError.write(Data("is \(state) paged \(paged) \(panel.page) near \(near) size \(Int(island.scene.row.height)) \(Int(island.scene.body))\n".utf8)); return }
    if message["mouse"] != nil || message["where"] != nil { buddy.stage(message); return }
    if message["check"] != nil { update.check(); return }
    if message["renew"] != nil { renew(); return }
    if message["open"] != nil { show(); return }
    if message["quiet"] != nil { pretend = false; arrange(); return }
    if let text = message["write"] as? String { field.stringValue = text; written = !text.isEmpty; if !paged && !working { open = true }; arrange() } else if let words = message["learned"] as? [String] { tell(learned: words) } else { receive(message) }
  }
}
