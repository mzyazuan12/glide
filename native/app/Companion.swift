// What you see of Glide: its yellow pointer, and a small bubble under it that
// opens when there is something to say. At rest only the pointer is there. The
// shortcut brings it to your mouse; while it works, it is where the work is, with
// the step it is at right below; then it flies home.

import AppKit

final class BubblePanel: NSPanel {
  var mayType = true
  override var canBecomeKey: Bool { mayType }
  override var canBecomeMain: Bool { false }
  override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame } // it may hang over an edge
}

final class Field: NSTextField { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

// Everything in the bubble that is not a button or text you write moves Glide.
final class Sheet: NSView {
  var press: (NSEvent) -> Void = { _ in }, menuFor: (NSEvent) -> Void = { _ in }
  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let hit = super.hitTest(point) else { return nil }
    return hit is Field || hit is NSText || hit is Pill || hit is Sign ? hit : self
  }
  override func mouseDown(with event: NSEvent) { press(event) }
  override func rightMouseDown(with event: NSEvent) { menuFor(event) }
}

final class Companion: NSObject, NSTextFieldDelegate {
  private enum State { case resting, listening, running, asking, question, finished, update }
  static let widest: CGFloat = 320

  // ── Parts ──
  private let pointer = BubblePanel(contentRect: NSRect(origin: .zero, size: Dart.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  private let housing = NotchView()
  private let dock = BubblePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  private var notch = Notch.current()
  private var rowSize = NSSize.zero
  private var bubble: BubblePanel { docked ? dock : floating }
  private let floating = BubblePanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 40), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  private let dart = Dart(), sheet = Sheet(frame: NSRect(x: 0, y: 0, width: 200, height: 40)), sign = Sign(), ear = Sign()
  private let field = Field(), line = NSTextField(wrappingLabelWithString: ""), question = NSTextField(wrappingLabelWithString: ""), learned = NSTextField(labelWithString: "")
  private let box = NSView(), stop = Pill("Stop", symbol: "stop.fill"), fix = Pill("Fix this", strong: true), undo = Pill("Undo", small: true)
  private var answerPanel: AnswerPanel?
  private var streamingAnswer = false, startedSpeech = false
  private let send = Pill("Send", symbol: "arrow.up", strong: true)
  private let collapse = Pill("Collapse", symbol: "chevron.up")
  private var docked = Settings.docked
  private var choices: [Pill] = []
  private let engine = Engine(), ears = Ears(), watcher = Watcher()
  let settings: SettingsWindow, setup: SetupWindow
  var onClose: () -> Void = {}
  var installing: Bool { update.busy }
  private var screenObserver: NSObjectProtocol?
  private var closed = false

  // ── What is going on ──
  private var state = State.resting { didSet { engine.busy = working; watchSilence() } }
  private var working: Bool { [.listening, .running, .asking, .question].contains(state) }
  private var open = false          // the line to write in is there
  private var out = false           // it left its place for your mouse or for work
  private var pointing = false      // its marks are on the screen and do the talking
  private var task = "", spokenTask = "", composing = false, problem = false
  private var learnedNow: [String] = []
  private var fold: Timer?, silence: Timer?, watch: Any?, watchHere: Any?
  private static let patience = Double(ProcessInfo.processInfo.environment["GLIDE_PATIENCE"] ?? "") ?? 60 // seconds

  override init() {
    settings = SettingsWindow()
    setup = SetupWindow()
    super.init()
    for panel in [pointer, floating, dock] {
      panel.isOpaque = false
      panel.backgroundColor = .clear
      panel.hasShadow = panel === floating
      panel.level = testing == nil ? NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1) : .normal
      panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
      panel.hidesOnDeactivate = false
      panel.isReleasedWhenClosed = false
      panel.animationBehavior = .none
      panel.alphaValue = 0
    }
    pointer.contentView = dart
    pointer.mayType = false // dragging it leaves the keyboard where it is
    pointer.acceptsMouseMovedEvents = true // so the mouse is followed over it too
    floating.becomesKeyOnlyIfNeeded = true
    dock.becomesKeyOnlyIfNeeded = true
    dock.contentView = housing
    dock.appearance = NSAppearance(named: .darkAqua)
    dock.alphaValue = 1
    housing.activate = { [weak self] in self?.activateDock() }
    housing.press = { [weak self] event in
      guard let self else { return }
      if self.docked && !self.working && !self.pointing && self.drag(event, fromDock: true) { return }
      self.activateDock()
    }
    housing.settings = { [weak self] in self?.openSettings() }
    housing.menuFor = { [weak self] event in if let self { self.menu(event, in: self.housing) } }
    configureSurface()
    send.press = { [weak self] in self?.submit(later: false) }
    collapse.press = { [weak self] in self?.putAway() }

    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.cell?.wraps = true
    field.cell?.isScrollable = false
    field.cell?.usesSingleLineMode = false
    field.delegate = self
    line.font = .systemFont(ofSize: 13.5, weight: .medium)
    line.isSelectable = false
    line.maximumNumberOfLines = 9
    question.font = .systemFont(ofSize: 14, weight: .semibold)
    question.isSelectable = false
    question.maximumNumberOfLines = 6
    learned.font = .systemFont(ofSize: 12)
    learned.textColor = .labelColor.withAlphaComponent(0.75)
    box.wantsLayer = true
    box.layer?.cornerRadius = 10
    for view in [send, collapse, box, sign, ear, line, question, field, stop, fix, learned, undo] as [NSView] { view.wantsLayer = true; view.isHidden = true; sheet.addSubview(view) }

    dart.toolTip = "Click to tell Glide what to do. Drag to move it, right-click for the menu."
    dart.press = { [weak self] event in if let self, !self.drag(event) { if self.update.waits && !self.working { self.renew(); return }; self.open || self.state != .resting ? self.menu(event, in: self.dart) : self.show(typing: true) } }
    dart.menuFor = { [weak self] event in if let self { self.menu(event, in: self.dart) } }
    sheet.press = { [weak self] event in
      guard let self else { return }
      if self.docked && !self.working { self.show(typing: true) }
      else if self.docked || !self.drag(event) { self.write() }
    }
    sheet.menuFor = { [weak self] event in if let self { self.menu(event, in: self.sheet) } }
    sign.press = { [weak self] in self?.toggleTalk() }
    ear.press = sign.press
    stop.press = { [weak self] in self?.halt() }
    fix.press = { [weak self] in self?.setup.show(.permissions) }
    undo.press = { [weak self] in if let self { Words.shared.undo(self.learnedNow); self.learnedNow = []; self.arrange() } }
    settings.onSave = { [weak self] in self?.engine.renew() }
    settings.onPlacement = { [weak self] in self?.refreshSurface() }
    settings.onFind = { [weak self] in self?.engine.send(["type": "find"]) }
    settings.onSetup = { [weak self] in self?.setup.show(.welcome) }
    settings.onCheck = { [weak self] in self?.engine.send(["type": "check"]) }
    setup.onFind = settings.onFind
    setup.onCheck = settings.onCheck
    setup.onChange = { [weak self] in self?.engine.renew(); if Settings.welcomed { self?.refreshSurface() } }
    setup.onDone = { [weak self] task in self?.begin(with: task) }
    update.onFound = { [weak self] in
      guard let self else { return }
      self.dart.update = self.update.waits ? self.update.found?.version ?? "" : ""
      // Not into a task, a sentence or something half written: then the badge says it.
      if !self.closed && !self.open && !self.working && !self.written && !self.ears.on && self.state != .update { self.offer(); self.foldLater(15) }
    }
    engine.onMessage = { [weak self] message in self?.receive(message) }
    ears.onOpen = { [weak self] in self?.watchSilence(); self?.arrange(); self?.engine.prime() }
    ears.onVoice = { [weak self] on in self?.voice(on) }
    ears.onLevel = { [weak self] level in self?.sign.hear(level); self?.ear.hear(level); if self?.dart.mood == .listening { self?.dart.hear(level) } }
    ears.onText = { [weak self] text in self?.heard(text) }
    ears.onTrouble = { [weak self] why in self?.note(why) }
    Voice.shared.trouble = { [weak self] why in self?.note(why) }
    Voice.shared.onTalk = { [weak self] on in self?.ears.mute(on) }
    watcher.onLearn = { [weak self] words in self?.tell(learned: words) }
    screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
      guard let self, !self.closed else { return }
      self.notch = Notch.current()
      self.place()
      self.arrange()
    }
  }

  private func activateDock() {
    if !docked { setDocked(true); return }
    if working { write(); return }
    if open && !written && state == .resting { putAway() }
    else { show(typing: true) }
  }

  private func setDocked(_ value: Bool) {
    if !value && !Settings.stays { Settings.stays = true }
    Settings.defaults.set(value, forKey: "docked")
    refreshSurface()
  }

  // Reuse the editor, microphone, task and Stop button in both placements.
  private func configureSurface() {
    sheet.removeFromSuperview()
    sheet.alphaValue = 1
    sheet.isHidden = false
    field.font = .systemFont(ofSize: docked ? 16 : 14)
    if docked {
      floating.orderOut(nil)
      floating.contentView = nil
      housing.addSubview(sheet)
      sheet.autoresizingMask = []
    } else {
      sheet.frame = NSRect(origin: .zero, size: floating.frame.size)
      floating.contentView = glass(around: sheet, radius: 17)
      floating.contentView?.autoresizingMask = [.width, .height]
      sheet.autoresizingMask = [.width, .height]
      dock.ignoresMouseEvents = false
      dock.mayType = false
    }
  }

  private func refreshSurface() {
    guard !closed else { return }
    if docked != Settings.docked {
      let editing = field.currentEditor() != nil
      if editing { giveKeysBack() }
      ticker.stop()
      let bringHome = Settings.docked && here && !working && !calm
      returning = false
      docked = Settings.docked
      if !working { out = bringHome; flight = nil }
      talks = false
      rowSize = .zero
      fitted = nil
      configureSurface()
      place()
      arrange()
      if bringHome { goHome() }
      if editing { write() }
    } else { place(gently: !docked) }
  }

  // ── Moving ──

  private var tipX = Spring(0, stiff: 900, damp: 56), tipY = Spring(0, stiff: 900, damp: 56) // the pointer's tip, from the lower left of the main screen
  private var left = Spring(0, stiff: 330, damp: 31), top = Spring(0, stiff: 330, damp: 31), wide = Spring(60, stiff: 420, damp: 34), tall = Spring(30, stiff: 420, damp: 34) // the bubble follows, a little behind
  private var returning = false
  private var flight: (from: CGPoint, bend: CGPoint, to: CGPoint, begun: Double, seconds: Double)?
  private var ticker: Ticker { docked ? dockTicker : pointerTicker }
  private lazy var dockTicker = Ticker(housing) { [weak self] time in self?.move(time) ?? false }
  private lazy var pointerTicker = Ticker(dart) { [weak self] time in self?.move(time) ?? false }
  private var tip: CGPoint { CGPoint(x: tipX.value, y: tipY.value) }
  private var goal: CGPoint { flight?.to ?? CGPoint(x: tipX.goal, y: tipY.goal) }

  private func move(_ time: CGFloat) -> Bool {
    let before = tipX.value
    if let now = flight {
      let part = min(1, (CACurrentMediaTime() - now.begun) / now.seconds), t = CGFloat(part * part * part * (10 - 15 * part + 6 * part * part)) // slow at both ends, like a hand
      tipX.jump((1 - t) * (1 - t) * now.from.x + 2 * (1 - t) * t * now.bend.x + t * t * now.to.x)
      tipY.jump((1 - t) * (1 - t) * now.from.y + 2 * (1 - t) * t * now.bend.y + t * t * now.to.y)
      if part >= 1 {
        flight = nil
        if returning { land() }
      }
    } else { tipX.step(time); tipY.step(time) }
    follow()
    for spring in [\Companion.left, \.top, \.wide, \.tall] { self[keyPath: spring].step(time) }
    settle()
    dart.lean(time > 0 ? (tipX.value - before) / time : 0)
    return flight != nil || ![tipX, tipY, left, top, wide, tall].allSatisfy(\.still)
  }

  private func settle() {
    let test = testing != nil // tests stay off the screen, but for a hair: macOS takes no picture of a window that is all outside
    pointer.setFrameOrigin(NSPoint(x: test ? 2 - Dart.size.width : tipX.value - Dart.tip.x, y: tipY.value - Dart.tip.y))
    if docked {
      positionDock(size: NSSize(width: wide.value, height: tall.value))
      return
    }
    if bubble.isVisible { bubble.setFrame(NSRect(x: test ? 2 - max(30, wide.value) : left.value, y: top.value - tall.value, width: max(30, wide.value), height: max(28, tall.value)), display: true) }
  }

  // Skip relayout when only the task pointer moved.
  private struct Layout: Equatable {
    let notch: Notch
    let size, row: CGSize
  }
  private var fitted: Layout?
  private func positionDock(size: NSSize? = nil) {
    guard let notch, docked || (notch.attached && Settings.stays) else {
      if dock.isVisible { dock.orderOut(nil) }
      return
    }
    var frame = notch.frame(size ?? notch.compact)
    if testing != nil { frame.origin.x = 2 - frame.width }
    if dock.frame != frame { dock.setFrame(frame, display: false) }
    let row = docked ? rowSize : .zero
    let layout = Layout(notch: notch, size: frame.size, row: row)
    if fitted != layout {
      housing.fit(notch, sheet: docked ? sheet : nil, row: row)
      fitted = layout
    }
    housing.showPointer(docked && !out, listening: ears.on)
    if !dock.isVisible {
      dock.displayIfNeeded()
      if testing != nil { dock.orderBack(nil); note("notch", dock) } else { dock.orderFrontRegardless() }
    }
  }

  // The bubble hangs right under the pointer, on the screen the pointer is on.
  private func follow() {
    guard !docked, let screen = Companion.screen(at: goal) else { return } // no display at all for a moment
    let area = screen.visibleFrame.insetBy(dx: 8, dy: 8), at = tip
    left.goal = max(area.minX, min(at.x + 16, area.maxX - wide.goal))
    let under = at.y - 23
    top.goal = goal.y - 23 - tall.goal < area.minY ? at.y + 9 + tall.goal : under
  }

  static func screen(at point: CGPoint) -> NSScreen? { NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first }

  // Points of the engine count from the upper left corner of the main screen.
  private static func here(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: (NSScreen.screens.first?.frame.height ?? 0) - y) }

  private func go(to point: CGPoint) { flight = nil; tipX.goal = point.x; tipY.goal = point.y; ticker.start() }

  private func fly(to point: CGPoint, ms: Double? = nil) {
    let from = tip, far = hypot(point.x - from.x, point.y - from.y)
    guard far > 2 else { return }
    guard here, !calm else { flight = nil; tipX.jump(point.x); tipY.jump(point.y); follow(); left.jump(left.goal); top.jump(top.goal); settle(); return }
    let seconds = (ms ?? min(640, max(200, 130 + 80 * log2(Double(far) / 40 + 1)))) / 1000, bow = min(60, far * 0.13)
    flight = (from, CGPoint(x: (from.x + point.x) / 2 - (point.y - from.y) / far * bow, y: (from.y + point.y) / 2 + (point.x - from.x) / far * bow), point, CACurrentMediaTime(), max(0.05, seconds))
    ticker.start()
  }

  // Where the tip rests.
  private static func room(_ screen: NSScreen) -> NSRect {
    let area = screen.visibleFrame
    return NSRect(x: area.minX + 14, y: area.minY + 36, width: max(1, area.width - 14 - 38), height: max(1, area.height - 36 - 14))
  }
  private var home: CGPoint {
    if docked, let notch { return notch.tip }
    guard let screen = out ? NSScreen.screens.first : Companion.screen(at: tip) else { return tip }
    let room = Companion.room(screen), spot = Settings.spot
    return CGPoint(x: room.minX + spot.x * room.width, y: room.minY + spot.y * room.height)
  }

  private func place(gently: Bool = false) {
    if docked {
      if let notch {
        let size = notch.size(for: rowSize)
        wide.jump(size.width); tall.jump(size.height)
      }
      settle()
    } else { positionDock() }
    guard !out else { return }
    if gently { fly(to: home) } else { flight = nil; tipX.jump(home.x); tipY.jump(home.y); follow(); left.jump(left.goal); top.jump(top.goal); settle() }
    present(Settings.stays || open || state != .resting)
  }

  // It goes where it is dragged and rests there from then on. Near the middle
  // and the edges it lines up by itself. False if it was only a click.
  private func drag(_ event: NSEvent, fromDock: Bool = false) -> Bool {
    guard event.type == .leftMouseDown, let source = event.window else { return false }
    let from = source.convertPoint(toScreen: event.locationInWindow)
    let start = fromDock ? CGPoint(x: from.x - 7, y: from.y + 8) : tip
    var targeted = false
    var moved = false, lined = false, spot = Settings.spot
    // Use each event's screen location, including the final mouse-up. Sampling
    // the live mouse here can skip the whole gesture on a quick trackpad drag.
    var released = false
    while !released, let next = source.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
      released = next.type == .leftMouseUp
      let hand = next.window?.convertPoint(toScreen: next.locationInWindow) ?? next.locationInWindow
      if !moved && hypot(hand.x - from.x, hand.y - from.y) < 4 { continue }
      guard let screen = Companion.screen(at: hand) else { continue }
      let inside = notch?.target.contains(hand) == true
      if fromDock && !moved && inside {
        if released { return true }
        continue
      }
      if fromDock && !moved {
        returning = false
        flight = nil
        out = true
        present(true)
      }
      moved = true
      if inside != targeted {
        targeted = inside
        housing.showPointer(false, targeted: inside)
        if inside { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
      }
      if inside, let notch {
        flight = nil
        tipX.jump(notch.tip.x); tipY.jump(notch.tip.y)
        settle()
        continue
      }
      let room = Companion.room(screen), to = CGPoint(x: start.x + hand.x - from.x, y: start.y + hand.y - from.y)
      let corner = CGPoint(x: Companion.lined(to.x, [room.minX, room.midX, room.maxX], room.minX, room.maxX), y: Companion.lined(to.y, [room.minY, room.maxY], room.minY, room.maxY))
      let now = corner.x != to.x || corner.y != to.y
      if now && !lined { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
      lined = now
      flight = nil
      tipX.jump(corner.x)
      tipY.jump(corner.y)
      _ = move(1 / 60)
      spot = CGPoint(x: (corner.x - room.minX) / room.width, y: (corner.y - room.minY) / room.height)
    }
    if moved {
      out = false
      if targeted {
        if state == .resting && !written && !ears.on { open = false; giveKeysBack() }
        if !docked { setDocked(true) } else { place(); arrange() }
      } else {
        Settings.spot = spot
        if fromDock { setDocked(false) }
      }
      ticker.start()
    }
    return moved
  }

  private static func lined(_ value: CGFloat, _ lines: [CGFloat], _ low: CGFloat, _ high: CGFloat) -> CGFloat {
    lines.first { abs($0 - value) < 12 } ?? min(max(value, low), high)
  }

  // ── Coming and going ──

  private var here = false // the pointer is up
  private func present(_ requested: Bool) {
    guard !closed else { return }
    if docked { housing.showPointer(!out, listening: ears.on) }
    let on = requested && (!docked || out)
    guard on != here else { return }
    here = on
    if on && !pointer.isVisible {
      settle()
      if testing != nil { pointer.orderBack(nil); note("pointer", pointer) } else { pointer.orderFrontRegardless() }
      dart.layer?.pop(0.3)
    }
    NSAnimationContext.runAnimationGroup({ $0.duration = on ? 0.14 : 0.22; pointer.animator().alphaValue = on ? 1 : 0 }, completionHandler: { [weak self] in if let self, !self.here { self.pointer.orderOut(nil) } })
  }

  private var talks = false // the bubble is up
  private func speak(_ on: Bool, size: NSSize) {
    if docked {
      rowSize = on ? size : .zero
      guard let notch else { return }
      let target = notch.size(for: rowSize)
      // Order the first frame at the final screen coordinates. Only subsequent
      // transitions animate, always with the same top edge and camera center.
      if !dock.isVisible || calm {
        wide.jump(target.width); tall.jump(target.height)
      } else {
        wide.goal = target.width; tall.goal = target.height
      }
      settle()
      if !wide.still || !tall.still { ticker.start() }
      return
    }
    if on {
      // Growing, it keeps up with the words; shrinking, it takes its time.
      for (spring, goal) in [(\Companion.wide, size.width), (\Companion.tall, size.height)] {
        let grows = goal > self[keyPath: spring].value + 1
        self[keyPath: spring].stiff = grows ? 1400 : 420
        self[keyPath: spring].damp = grows ? 75 : 34
        self[keyPath: spring].goal = goal
      }
      // A word more never waits for the edge to reach it.
      if talks && size.width > wide.value { wide.jump(size.width); follow(); left.jump(left.goal); settle() }
      if !talks {
        talks = true
        // It grows out of the pointer.
        if !bubble.isVisible { wide.jump(44); tall.jump(28); wide.goal = size.width; tall.goal = size.height; follow(); left.jump(tip.x + 12); top.jump(top.goal + 6) }
        if testing != nil { bubble.orderBack(nil); note("bubble", bubble) } else { bubble.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.13; bubble.animator().alphaValue = 1 }
      }
      if calm { wide.jump(size.width); tall.jump(size.height) }
    } else if talks {
      talks = false
      wide.goal = 40
      tall.goal = 28
      NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; bubble.animator().alphaValue = 0 }, completionHandler: { [weak self] in if let self, !self.talks { self.floating.orderOut(nil) } })
    }
    follow()
    ticker.start()
  }

  private func note(_ name: String, _ window: NSWindow) { FileHandle.standardError.write(Data("\(name) \(window.windowNumber)\n".utf8)) }

  // Opens the line to write in: beside your mouse, or where Glide rests.
  func show(typing: Bool, beside: Bool = false) {
    guard !closed, !update.busy else { return }
    guard Settings.welcomed || testing != nil else { setup.show(); return }
    answerPanel?.dismiss()
    if state == .update { ask("", []); line.stringValue = ""; state = .resting }
    guard !Settings.model.isEmpty else { setup.show(.tool); return }
    fold?.invalidate()
    if state == .finished { state = .resting; line.stringValue = ""; learnedNow = []; problem = false }
    if !here && !out && (!docked || !dock.isVisible) { place() }
    if !docked && beside && Settings.comes && !working {
      let mouse = NSEvent.mouseLocation, area = (Companion.screen(at: mouse)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)).insetBy(dx: 24, dy: 40)
      let to = CGPoint(x: min(max(mouse.x + 22, area.minX), area.maxX), y: min(max(mouse.y - 16, area.minY), area.maxY))
      if !here { flight = nil; tipX.jump(to.x); tipY.jump(to.y) } else { fly(to: to) }
      out = true
    }
    open = true
    present(true)
    watchMouse()
    arrange()
    if typing {
      write()
      if testing == nil { engine.prime() }
    }
    if Settings.talk && Ears.canResume { talk(true) }
  }

  // ── A new Glide ──

  private let update = Update()

  // An older Glide is used again after the update.
  private func offer() {
    guard let new = update.found, !update.busy else { return }
    fold?.invalidate()
    talk(false)
    open = false
    problem = false
    state = .update
    line.stringValue = "Glide keeps your settings and won’t reset permissions."
    ask("Glide \(new.version) is here. You have \(Update.version).", ["Update", "Not now"])
    choices[0].press = { [weak self] in self?.renew() }
    choices[1].press = { [weak self] in self?.clear() }
    if !here && !out && (!docked || !dock.isVisible) { place() }
    present(true)
    arrange()
  }

  private func renew() {
    guard !update.busy else { return }
    fold?.invalidate()
    talk(false)
    open = false
    ask("", [])
    state = .update
    present(true)
    update.install({ [weak self] step in self?.say(step); self?.arrange() }, failed: { [weak self] why in
      self?.dart.update = ""
      self?.tell(why)
    })
  }

  @objc private func menuUpdate() {
    if update.waits { offer(); return }
    update.check { [weak self] newer in
      guard let self, newer != true, !self.working, !self.open else { return }
      if newer == nil { self.tell("GitHub did not answer. Try again later."); return }
      self.tell("You have the newest Glide, \(Update.version).")
      self.problem = false
      self.arrange()
    }
  }

  // One press opens it and listens. While something is being done, a press only
  // switches the microphone, so asking for a change never stops the work.
  private var called = Date.distantPast
  func shortcut() {
    guard !closed, !update.busy else { return }
    if setup.pressed() { return }
    called = Date()
    if Voice.shared.talks { Voice.shared.hush() } // a press also means: I have heard enough
    if !working && open && ears.on { putAway(); return }
    if working && ears.on { talk(false); return }
    if !working { show(typing: true, beside: true) }
    if open || working { talk(true) }
  }

  private func putAway() {
    talk(false)
    halt()
    clear()
    giveKeysBack()
  }

  // Everything is over: the bubble closes and the pointer flies home.
  private func clear() {
    Voice.shared.hush()
    fold?.invalidate()
    if !Settings.talk { talk(false) } // opened with the shortcut, it closes with the bubble
    kept = ""
    line.stringValue = ""
    field.stringValue = ""
    written = false
    open = false
    pointing = false
    problem = false
    learnedNow = []
    task = ""
    if state != .resting { state = .resting }
    arrange()
    goHome()
  }

  private func goHome() {
    guard out else { present(Settings.stays); return }
    let to = home
    if docked {
      if here && !calm && hypot(to.x - tip.x, to.y - tip.y) > 2 {
        returning = true
        fly(to: to, ms: 280)
      } else { land() }
    } else {
      out = false
      if Settings.stays { fly(to: to) } else { present(false) }
    }
    watchMouse()
  }

  private func land() {
    returning = false
    flight = nil
    out = false
    tipX.jump(home.x); tipY.jump(home.y)
    here = false
    pointer.orderOut(nil)
    housing.showPointer(true, listening: ears.on)
  }

  private func begin(with task: String) {
    guard !closed, !installing else { return }
    refreshSurface()
    guard !task.isEmpty else { show(typing: true); return }
    // A suggestion is already a complete task. It must never be learned as
    // a correction to a previous sentence or require a simulated Return.
    fold?.invalidate()
    if working { engine.send(["type": "submit", "text": task, "later": true]); return }
    ask("", [])
    spokenTask = ""
    pointing = false
    open = ears.on
    state = .running
    present(true)
    say(task)
    arrange()
    sendTask(task, later: false)
  }

  // ── What is in the bubble ──

  private static let hint: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 14)]

  private func size(_ label: NSTextField, _ width: CGFloat) -> NSSize {
    let fits = label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 1000))
    return NSSize(width: min(width, ceil(fits.width) + 1), height: ceil(fits.height))
  }

  // The line somebody writes in, as wide and high as the words in it.
  private func fieldSize(_ width: CGFloat, least: CGFloat) -> NSSize {
    let text = field.stringValue.isEmpty ? field.placeholderAttributedString ?? NSAttributedString() : NSAttributedString(string: field.stringValue, attributes: [.font: field.font!])
    let fits = text.boundingRect(with: NSSize(width: width - 6, height: 2000), options: [.usesLineFragmentOrigin, .usesFontLeading])
    return NSSize(width: min(width, max(least, ceil(fits.width) + 8)), height: min(168, max(18, ceil(fits.height) + 1)))
  }

  // Puts everything in its place, counted from the upper left, and opens the
  // bubble as large as that needs.
  func arrange() {
    guard !closed else { return }
    let listening = ears.on || pretend
    dart.mood = state == .running ? .thinking : listening ? .listening : .still
    let all = [send, collapse, box, sign, ear, line, question, field, stop, fix, learned, undo] + choices as [NSView]
    var shown: [NSView] = [], size = NSSize(width: 0, height: 0)
    func put(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ wide: CGFloat? = nil, _ tall: CGFloat? = nil) {
      view.frame = NSRect(x: x, y: y, width: wide ?? view.frame.width, height: tall ?? view.frame.height)
      size = NSSize(width: max(size.width, view.frame.maxX), height: max(size.height, view.frame.maxY))
      shown.append(view)
    }
    var hint = listening ? "Listening…" : "What should I do?"
    if state == .question { hint = listening ? "Say or type your answer" : "Type your answer" } else if state == .running || state == .asking { hint = "Change or add something" }
    field.placeholderAttributedString = NSAttributedString(string: hint, attributes: Companion.hint)
    switch state {
    case .resting where !open, .asking: break // the question itself is on the card by the thing it is about
    case .resting, .listening:
      sign.kind = listening ? .wave : .microphone
      put(sign, 9, 8)
      let words = docked ? fieldSize(358, least: 358) : fieldSize(Companion.widest - 52, least: 158)
      put(field, docked ? 42 : 35, docked ? 9 : 10, words.width, words.height)
      if docked { put(written ? send : collapse, field.frame.maxX + 10, 8) }
      size = NSSize(width: size.width + 12, height: size.height + 11)
    case .running where pointing && !listening && !written: break
    case .running:
      sign.kind = .dots
      put(sign, 11, 8)
      let words = self.size(line, 232)
      put(line, 37, 10.5, words.width, words.height)
      put(stop, max(37 + words.width, 100) + 8, 8)
      var y = max(38, 10.5 + words.height + 11)
      if listening || written {
        ear.kind = listening ? .wave : .microphone
        put(ear, 9, y - 2)
        let words = fieldSize(Companion.widest - 52, least: 150)
        put(field, 35, y, words.width, words.height)
        y += words.height + 11
      }
      size = NSSize(width: size.width + 9, height: y)
    case .question:
      // The question, its answers to pick from, and a line for another answer.
      let words = self.size(question, Companion.widest - 28)
      put(question, 14, 12, words.width, words.height)
      var x: CGFloat = 13, y = 12 + words.height + 10
      for choice in choices {
        if x > 13 && x + choice.frame.width > Companion.widest - 13 { x = 13; y += 34 }
        put(choice, x, y)
        x += choice.frame.width + 7
      }
      if !choices.isEmpty { y += 38 }
      let wide = max(244, size.width - 13), answer = fieldSize(wide - 50, least: wide - 50)
      put(box, 13, y, wide, answer.height + 14)
      ear.kind = listening ? .wave : .microphone
      put(ear, 19, y + (answer.height + 14 - 22) / 2)
      put(field, 45, y + 7, wide - 50, answer.height)
      size = NSSize(width: size.width + 13, height: y + answer.height + 14 + 13)
      box.effectiveAppearance.performAsCurrentDrawingAppearance { box.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor }
    case .update where choices.isEmpty:
      sign.kind = .dots
      let words = self.size(line, 232)
      put(sign, 11, 8)
      put(line, 37, 10.5, words.width, words.height)
      size = NSSize(width: size.width + 14, height: words.height + 21)
    case .update:
      let words = self.size(question, Companion.widest - 28)
      put(question, 14, 12, words.width, words.height)
      let more = self.size(line, Companion.widest - 28)
      put(line, 14, 12 + words.height + 3, more.width, more.height)
      var x: CGFloat = 13
      for choice in choices { put(choice, x, 12 + words.height + 3 + more.height + 11); x += choice.frame.width + 7 }
      size = NSSize(width: size.width + 14, height: size.height + 13)
    case .finished where pointing && learnedNow.isEmpty: break // the marks say it
    case .finished:
      sign.kind = problem ? .problem : .tick
      var y: CGFloat = 10.5
      if !pointing && !line.stringValue.isEmpty {
        put(sign, 10, 8)
        let words = self.size(line, Companion.widest - 36 - 14)
        put(line, 36, y, words.width, words.height)
        y += words.height + 10
      }
      if problem && showsFix { put(fix, 36, y); y += 28 + 11 }
      if !learnedNow.isEmpty {
        learned.stringValue = "Learned " + learnedNow.map { "“\($0)”" }.joined(separator: ", ")
        learned.sizeToFit()
        put(learned, pointing ? 13 : 36, y + 3, min(learned.frame.width, 210))
        put(undo, learned.frame.maxX + 8, y)
        y += 22 + 10
      }
      size = NSSize(width: size.width + 14, height: y)
    }
    for view in all where view.isHidden != !shown.contains(view) {
      view.isHidden = !shown.contains(view)
      if !view.isHidden && !calm {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.18
        view.layer?.add(fade, forKey: "in")
      }
    }
    speak(!shown.isEmpty, size: size)
    watchMouse()
  }

  // New words slide in over the old ones.
  private func say(_ text: String) {
    guard line.stringValue != text else { return }
    if !line.stringValue.isEmpty && !text.isEmpty && !calm {
      let change = CATransition()
      change.type = .push
      change.subtype = .fromTop
      change.duration = 0.22
      change.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
      line.layer?.add(change, forKey: "change")
    }
    line.stringValue = text
  }

  // ── The keyboard ──

  // It comes to the bubble. What is in the line already stays.
  private func write() {
    guard testing == nil, !field.isHidden || open else { return }
    bubble.mayType = true
    bubble.makeKey()
    guard field.currentEditor() == nil else { return }
    bubble.makeFirstResponder(field)
    toEnd()
  }

  private func toEnd() { field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0) }

  // The app underneath gets the keyboard back, so what Glide types lands there.
  private func giveKeysBack() {
    bubble.mayType = false
    if field.currentEditor() != nil { bubble.makeFirstResponder(nil) }
    guard bubble.isKeyWindow else { return }
    bubble.orderOut(nil)
    if docked || talks { bubble.orderFrontRegardless() }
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
    // With the first letter the microphone goes off: a voice in the room or a
    // video must not take the line, or the keyboard, from somebody who types.
    if ears.on {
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
      if !field.stringValue.isEmpty { field.stringValue = ""; controlTextDidChange(Notification(name: NSControl.textDidChangeNotification)); if Settings.talk && Ears.canResume { talk(true) } } else if state == .resting || state == .finished { putAway() } else { halt() }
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
    giveKeysBack()
    engine.send(["type": "submit", "text": text, "later": later])
    if Settings.talk && Ears.canResume { talk(true) }
  }

  private func learn(_ words: [String]) { if Settings.learns { learnedNow += words } else { Words.shared.undo(words) } }

  // Something was learned after the work: say so, with a way back.
  private func tell(learned words: [String]) {
    guard state == .resting || state == .finished, !written else { learnedNow += words; return }
    fold?.invalidate()
    if state == .resting { line.stringValue = "" ; problem = false }
    learnedNow = words
    state = .finished
    present(true)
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
  private var shouldSpeak: Bool {
    !Settings.voice.isEmpty && !spokenTask.isEmpty && !speaking && !written && field.stringValue.isEmpty
  }

  private func answer(_ text: String) {
    if shouldSpeak { Voice.shared.say(text) }
  }

  private func resetAnswer() {
    if startedSpeech { Voice.shared.hush() }
    startedSpeech = false
    streamingAnswer = false
    answerPanel?.dismiss()
  }

  private func previewAnswer(_ text: String) {
    guard !text.isEmpty else { resetAnswer(); return }
    guard state == .running, !closed else { return }
    if answerPanel == nil { answerPanel = AnswerPanel() }
    streamingAnswer = answerPanel?.show(text, continuing: streamingAnswer) == true
    if !startedSpeech, shouldSpeak, let first = Voice.firstSentence(text) {
      startedSpeech = true
      Voice.shared.startAnswer(first)
    }
  }

  // ── Talking ──

  private func toggleTalk() { if ears.on { Settings.talk = false }; talk(!ears.on) }

  private func talk(_ on: Bool) {
    if !on {
      let was = ears.on
      ears.stop() // also while macOS still asks for the microphone
      kept = ""
      guard was else { return }
      engine.send(["type": "quiet"])
      if !written { field.stringValue = "" }
      arrange()
      return
    }
    guard !ears.on, !ears.starting else { return }
    Task { @MainActor in
      guard !closed else { return }
      do { try await ears.start() } catch {
        guard !closed else { return }
        // A task that runs goes on: only the bubble says it.
        if working { say(error.localizedDescription); arrange(); return }
        problem = true; state = .finished; open = false; say(error.localizedDescription); arrange(); foldLater(12)
      }
    }
  }

  private func voice(_ on: Bool) {
    speaking = on
    guard ears.on else { return }
    if on && field.stringValue.isEmpty == false { fold?.invalidate() }
    watchSilence()
    engine.send(["type": "voice", "on": on])
  }

  // The sentence so far, with your names put right.
  private func heard(_ text: String) {
    guard ears.on else { return }
    let sentence = Words.shared.fix(text, names: Names.known), words = kept + sentence
    if written { guard field.stringValue.isEmpty else { return }; written = false } // somebody typed: that stays
    if !words.isEmpty { fold?.invalidate(); answerPanel?.dismiss(); if docked && state == .resting { open = true } }
    if state == .finished && !words.isEmpty { line.stringValue = ""; learnedNow = []; problem = false; open = true; state = .resting }
    field.stringValue = words
    spoken = words
    toEnd()
    arrange()
    engine.send(["type": "words", "text": sentence])
  }

  // Quiet for long enough: the sentence gets its final words.
  private func closeSentence() {
    let session = ears.wanted, before = spoken
    Task { @MainActor in
      guard !closed, session == ears.wanted else { return }
      let text = await ears.settle(), words = Words.shared.fix(text, names: Names.known)
      guard !closed, session == ears.wanted, ears.on, !written else { return }
      if !words.isEmpty && spoken == before { field.stringValue = kept + words; spoken = kept + words; toEnd(); arrange() }
      if !spokenTask.isEmpty { learn(Words.shared.learn(from: words, after: spokenTask)) }
      kept = ""
      engine.send(["type": "settled", "text": words])
    }
  }

  // Opened with the shortcut, the microphone does not stay on by itself.
  private func watchSilence() {
    silence?.invalidate()
    silence = nil
    guard ears.on, !Settings.talk, !working else { return }
    silence = Timer.scheduledTimer(withTimeInterval: Companion.patience, repeats: false) { [weak self] _ in
      guard let self, self.ears.on, !Settings.talk, !self.working else { return }
      self.field.stringValue.isEmpty ? self.putAway() : self.talk(false)
    }
  }

  // ── What the engine says ──

  func receive(_ message: [String: Any]) {
    let text = message["text"] as? String ?? ""
    switch message["type"] as? String ?? "" {
    case "cursor":
      guard let x = message["x"] as? Double, let y = message["y"] as? Double else { break }
      let to = Companion.here(x, y)
      returning = false
      out = true
      if docked { housing.showPointer(false) }
      if let ms = message["fly"] as? Double { if !pointing { pointing = true; arrange() }; fly(to: to, ms: ms); break }
      if pointing { pointing = false; arrange() }
      present(true)
      go(to: to)
      if message["press"] as? Bool == true { dart.click() }
    case "marks": // they are gone: the user clicked, scrolled, or the time is over
      if pointing { pointing = false; if state == .finished { clear() } }
    case "kept":
      kept = text.isEmpty ? "" : text + " "
      if !written && !spoken.isEmpty && !spoken.hasPrefix(text) {
        spoken = kept + spoken
        field.stringValue = spoken
        toEnd()
        arrange()
      } // you went on talking: the next sentence belongs to this one
    case "checked": settings.checked(message["ok"] as? Bool == true, text); setup.checked(message["ok"] as? Bool == true, text)
    case "clear": if !written { field.stringValue = ""; spoken = ""; arrange() }
    case "settle": closeSentence()
    case "found":
      Settings.found(message["tools"] as? [[String: Any]] ?? [])
      settings.toolsChanged()
      setup.toolsChanged()
    case "gone": setup.engineGone()
    case "answer": previewAnswer(text)
    case "state": change(message, text)
    case "step": if state == .asking { state = .running }; say(text); arrange()
    case "said": if state == .asking { state = .running }; say(text); arrange()
    case "tasks":
      let waiting = message["waiting"] as? [String] ?? []
      if let next = waiting.first, state == .running { say("Next: \(next)" + (waiting.count > 1 ? ", and \(waiting.count - 1) more" : "")); arrange() }
    default: break
    }
  }

  private var showsFix = false

  private func change(_ message: [String: Any], _ text: String) {
    fold?.invalidate()
    problem = false
    switch message["state"] as? String ?? "" {
    case "listening":
      resetAnswer()
      task = ""
      line.stringValue = ""
      open = true
      state = .listening // the keyboard stays here: maybe it was a video that talked, and somebody wants to type
    case "running":
      resetAnswer()
      if let new = message["task"] as? String { task = new; spokenTask = message["spoken"] as? Bool == true ? new : ""; line.stringValue = new }
      if let new = message["change"] as? String { say("Changed: \(new)") }
      if let new = message["answer"] as? String { say(new) }
      ask("", [])
      if !written { field.stringValue = ""; spoken = ""; giveKeysBack() }
      if !ears.on { open = false }
      state = .running
    case "question":
      if !written { field.stringValue = "" }
      pointing = false
      ask(text, message["choices"] as? [String] ?? [])
      state = .question
      dart.layer?.pop(0.7)
      let picks = message["choices"] as? [String] ?? []
      answer(picks.isEmpty ? text : text + " " + picks.joined(separator: ", or ") + "?")
      // Nothing is typed until there is an answer, so the keyboard can come here.
      if !ears.on { DispatchQueue.main.async { self.write() } }
    case "asking": state = .asking; answer(text)
    case "setup":
      state = .resting
      open = false
      setup.show(.tool)
    default: // finished
      ask("", [])
      let done = message["outcome"] as? String == "done", stopped = message["outcome"] as? String == "stopped"
      let page = Companion.permission(message["code"] as? String ?? "", text)
      showsFix = page
      problem = !done && !stopped
      if !done && streamingAnswer { resetAnswer() }
      if startedSpeech {
        if shouldSpeak && done { Voice.shared.finishAnswer(text) } else { Voice.shared.hush() }
        startedSpeech = false
      } else if !stopped { answer(text.isEmpty ? "Done." : text) }
      let marks = message["marks"] as? Double ?? 0
      var separate = done && marks <= 0 && Notch.isAnswer(task: task, text: text, actions: message["actions"] as? Int)
      if separate {
        if answerPanel == nil { answerPanel = AnswerPanel() }
        separate = answerPanel?.show(text, continuing: streamingAnswer) == true
      } else if streamingAnswer { answerPanel?.dismiss() }
      streamingAnswer = false
      say((separate ? "Answered" : text.isEmpty ? done ? "Done" : "Stopped" : text) + (trouble.isEmpty ? "" : "\n\n" + trouble))
      let extra = trouble.isEmpty ? 0.0 : 6
      trouble = ""
      composing = false
      // Somebody is writing the next thing: the line stays, and that is all.
      if written { state = .resting; open = true; pointing = false; arrange(); return }
      open = false
      state = .finished
      present(true)
      if marks <= 0 { pointing = false }
      if done, let typed = message["typed"] as? [String], !spokenTask.isEmpty, Settings.learns { watcher.watch(typed: typed, heard: spokenTask) }
      // After something you said it listens a little longer, for the next thing.
      foldLater(marks > 0 ? marks / 1000 + 1 : page ? 60 : max(ears.on ? 10 : 0, min(16, 3.2 + Double(text.count) * 0.055 + (learnedNow.isEmpty ? 0 : 4) + (done ? 0 : 4)) + extra))
    }
    arrange()
  }

  private func foldLater(_ seconds: Double) {
    fold?.invalidate()
    fold = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
      guard let self, !self.written else { return }
      if Voice.shared.talks { self.foldLater(3); return }
      // Somebody is reading it.
      if (self.talks || self.docked) && self.bubble.frame.insetBy(dx: -6, dy: -6).contains(NSEvent.mouseLocation) { self.foldLater(2); return }
      Settings.talk && self.ears.on ? self.backToListening() : self.clear()
    }
  }

  private func backToListening() { line.stringValue = ""; learnedNow = []; problem = false; pointing = false; state = .resting; open = !docked; arrange(); goHome() }

  private func ask(_ text: String, _ answers: [String]) {
    question.stringValue = text
    choices.forEach { $0.removeFromSuperview() }
    choices = answers.enumerated().map { index, answer in
      let choice = Pill(answer, strong: index == 0)
      choice.isHidden = true
      choice.press = { [weak self] in self?.giveKeysBack(); self?.engine.send(["type": "submit", "text": answer, "later": false]) }
      sheet.addSubview(choice)
      return choice
    }
  }

  private static func permission(_ code: String, _ text: String) -> Bool { code == "accessibility" || text.contains("Screen Recording") || text.contains("screen stream") }

  // Clicks reach the pointer only right on the arrow, and never while it works:
  // its own clicks go through it to what is behind. While it works, the bubble
  // answers as soon as your hand brings the mouse to it.
  private func watchMouse() {
    if watch == nil {
      watch = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in self?.mouseMoved(event) }
      watchHere = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in self?.mouseMoved(event); return event }
    }
    mouseMoved(nil)
  }

  private func mouseMoved(_ event: NSEvent?) {
    let mouse = NSEvent.mouseLocation
    let onArrow = !(working || pointing) && dart.reach.offsetBy(dx: tip.x - Dart.tip.x, dy: tip.y - Dart.tip.y).contains(mouse)
    if pointer.ignoresMouseEvents == onArrow { pointer.ignoresMouseEvents = !onArrow }
    guard working else {
      if bubble.ignoresMouseEvents { bubble.ignoresMouseEvents = false }
      bubble.mayType = true // a click on the line is enough to write the next task
      return
    }
    let own = event?.cgEvent?.getIntegerValueField(.eventSourceUserData) == agentTag, inside = bubble.frame.contains(mouse)
    let blocked = state == .question ? !inside : own || !inside
    if event == nil || bubble.ignoresMouseEvents != blocked { bubble.ignoresMouseEvents = blocked; bubble.mayType = !blocked || state == .listening || state == .question }
  }

  // ── Menu ──

  func fill(_ menu: NSMenu) {
    menu.removeAllItems()
    let add = { (menu: NSMenu, title: String, action: Selector?, on: Bool, tag: Int) in let item = menu.addItem(withTitle: title, action: action, keyEquivalent: ""); item.target = self; item.state = on ? .on : .off; item.tag = tag }
    if Shortcut.works { add(menu, "Talk from anywhere: \(Settings.shortcut)", nil, false, 0) } else { add(menu, "Tell Glide what to do", #selector(menuOpen), false, 0) }
    menu.addItem(.separator())
    if Update.ready { add(menu, update.waits ? "Update to Glide \(update.found?.version ?? "")…" : "Check for updates…", #selector(menuUpdate), false, 0) }
    add(menu, "Settings…", #selector(openSettings), false, 0)
    add(menu, "Your words…", #selector(openWords), false, 0)
    add(menu, "Keep the microphone on", #selector(menuTalk), ears.on && Settings.talk, 0)
    add(menu, "Dock Glide in the notch", #selector(menuDock), docked, 0)
    if !docked {
      let where_ = NSMenu(), item = menu.addItem(withTitle: "Where Glide rests", action: nil, keyEquivalent: "")
      for (index, spot) in Settings.spots.enumerated() { add(where_, spot.name, #selector(menuSpot), hypot(spot.at.x - Settings.spot.x, spot.at.y - Settings.spot.y) < 0.002, index) }
      where_.addItem(.separator())
      where_.addItem(withTitle: "Or drag the pointer anywhere", action: nil, keyEquivalent: "")
      item.submenu = where_
      add(menu, "Show the pointer while it rests", #selector(menuStays), Settings.stays, 0)
    }
    menu.addItem(.separator())
    add(menu, "Set up Glide again…", #selector(openSetup), false, 0)
    add(menu, Shortcut.quitTitle, #selector(menuQuit), false, 0)
    if Shortcut.works { add(menu, "Quit Glide Completely", #selector(menuExit), false, 0) }
  }
  private func menu(_ event: NSEvent, in view: NSView) {
    let menu = NSMenu()
    fill(menu)
    NSMenu.popUpContextMenu(menu, with: event, for: view)
  }
  @objc private func menuDock() {
    setDocked(!docked)
  }
  @objc private func menuOpen() { show(typing: true) }
  @objc private func menuSpot(_ item: NSMenuItem) { Settings.spot = Settings.spots[item.tag].at; out = false; present(true); fly(to: home) }
  @objc func openSettings() { settings.show() }
  @objc private func openWords() { settings.show(.words) }
  @objc private func openSetup() { setup.show(.welcome) }
  @objc private func menuTalk() { Settings.talk = !(ears.on && Settings.talk); if Settings.talk { show(typing: false); if !Ears.canResume { talk(true) } } else { talk(false) }; watchSilence() }
  @objc private func menuStays() { Settings.stays.toggle(); if state == .resting && !open { place() } }
  @objc private func menuQuit() { onClose() }
  @objc private func menuExit() { NSApp.terminate(nil) }

  // Glide was opened.
  func start(_ reason: GlideSession.Open) {
    if docked { place(); arrange() } else { positionDock() }
    if testing == nil && notch?.attached != true {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
        guard let self, !self.closed, let refreshed = Notch.current(),
              self.notch == nil || refreshed.attached else { return }
        self.notch = refreshed
        self.place()
        self.arrange()
      }
    }
    update.start()
    guard Settings.welcomed || testing != nil else { setup.show(); return }
    if Settings.model.isEmpty { setup.show(.tool); return }
    if reason == .shortcut { shortcut(); return }
    if docked && reason == .launch {
      if Settings.talk && Ears.canResume { talk(true) }
      return
    }
    place()
    show(typing: reason == .reopen)
    if reason == .launch { foldLater(4) }
  }

  // Tests: a scene, without a model or a microphone.
  private var pretend = false
  func stage(_ message: [String: Any]) {
    if let text = message["hear"] as? String { // as if somebody were talking
      pretend = true; open = true; field.stringValue = text; field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0); arrange()
      for (index, level) in [0.2, 0.7, 0.45, 0.9, 0.55, 0.3].enumerated() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(index)) { self.sign.hear(Float(level)); self.ear.hear(Float(level)); self.dart.hear(Float(level) * 0.6) } }
      return
    }
    if message["check"] != nil { update.check(); return }
    if message["renew"] != nil { renew(); return }
    if message["open"] != nil { show(typing: false); return }
    if message["quiet"] != nil { pretend = false; arrange(); return }
    if message["where"] != nil { FileHandle.standardError.write(Data("where \(Int(tipX.value - Dart.tip.x)) \(Int(tipY.value - Dart.tip.y)) \(Int(left.value)) \(Int(top.value - tall.value)) \(Int(wide.value)) \(Int(tall.value))\n".utf8)); return }
    if let text = message["write"] as? String { open = true; field.stringValue = text; field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0); written = !text.isEmpty; arrange() } else if let words = message["learned"] as? [String] { tell(learned: words) } else { receive(message) }
  }

  func tell(_ text: String) { say(text); problem = true; showsFix = false; state = .finished; open = false; present(true); arrange(); foldLater(12) }
  func quit() {
    guard !closed else { return }
    closed = true
    engine.onMessage = { _ in }
    ears.stop()
    engine.stop()
    Voice.shared.hush()
    watcher.stop()
    update.stop()
    fold?.invalidate()
    silence?.invalidate()
    ticker.stop()
    if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    if let watch { NSEvent.removeMonitor(watch) }
    if let watchHere { NSEvent.removeMonitor(watchHere) }
    answerPanel?.dismiss()
    answerPanel = nil
    settings.close()
    setup.close()
    floating.orderOut(nil)
    dock.orderOut(nil)
    pointer.orderOut(nil)
  }
}
