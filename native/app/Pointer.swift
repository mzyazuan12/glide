// Glide's pointer. It rides beside your mouse, flies to where the work is, stays
// there while it shows you something, and comes back. It never takes a click.
//
// Nothing runs while your mouse rests: a movement of the mouse starts the pictures
// and they end when everything has come to a stop. Now and then it blinks.

import AppKit
import IOKit.pwr_mgt

// The displays, remembered, because this is asked for every picture.
enum Displays {
  private(set) static var all: [CGRect] = NSScreen.screens.map(\.frame)
  static func look() { all = NSScreen.screens.map(\.frame) }
  static func at(_ point: CGPoint) -> CGRect? { all.first { NSMouseInRect(point, $0, false) } ?? all.min { gap(point, $0) < gap(point, $1) } }
  private static func gap(_ point: CGPoint, _ rect: CGRect) -> CGFloat { hypot(max(rect.minX - point.x, 0, point.x - rect.maxX), max(rect.minY - point.y, 0, point.y - rect.maxY)) }
  static func screen(at point: CGPoint) -> NSScreen? { NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first }
  // Points of the engine count from the upper left corner of the main screen.
  static func here(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: (all.first?.height ?? 0) - y) }
}

final class Buddy {
  enum Mood { case still, listening, thinking }
  enum Place { case beside, out, home }

  private let panel = BubblePanel.clear(Buddy.square)
  private let view = NSView(frame: NSRect(origin: .zero, size: Buddy.square))
  private var figure: Figure = Settings.shape.make()
  private let tag = Tag()
  private static let pad: CGFloat = 20, square = NSSize(width: 92, height: 92)
  private var scale: CGFloat { Settings.small ? 0.74 : 1 }

  var home: () -> CGPoint = { .zero }          // its place in the notch
  var onHome: (Bool) -> Void = { _ in }        // it is there
  var covered: (CGPoint) -> Bool = { _ in false } // the mouse is on something of Glide's own
  private(set) var place = Place.home
  private var closed = false

  init() {
    panel.ignoresMouseEvents = true
    panel.alphaValue = 0
    panel.contentView = view
    view.wantsLayer = true
    view.setAccessibilityElement(false)
    tag.isHidden = true
    view.addSubview(tag)
    dress()
    if Settings.follows { place = .beside; mouse = NSEvent.mouseLocation; let to = beside(); x.jump(to.x); y.jump(to.y) }
  }

  // The colour, the shape or the size was changed.
  func dress() {
    figure.root.removeFromSuperlayer()
    figure = Settings.shape.make()
    figure.tint = Settings.tint
    view.layer?.addSublayer(figure.root)
    figure.root.transform = CATransform3DMakeScale(scale, scale, 1)
    arrange()
    figure.set(pose)
    ticker.start()
  }

  // ── Where it is ──

  private var x = Spring(0, response: 0.25, damping: 0.8), y = Spring(0, response: 0.25, damping: 0.8)
  private var flight: Flight?
  private var way = Beside()
  private(set) var mouse = CGPoint.zero
  private var moved = Date.distantPast
  var tip: CGPoint { CGPoint(x: x.value, y: y.value) }
  private lazy var ticker = Ticker(view) { [weak self] time in self?.step(time) ?? false }
  private static let cursor = CGFloat(min(4, max(1, UserDefaults(suiteName: "com.apple.universalaccess")?.double(forKey: "mouseDriverCursorSize") ?? 1)))

  private func beside() -> CGPoint {
    let screen = Displays.at(mouse) ?? .zero, size = CGSize(width: (figure.reach.width) * scale, height: figure.reach.height * scale)
    return way.tip(mouse: mouse, size: size, screen: screen, cursor: Buddy.cursor)
  }

  // Your mouse moved. While it works, that is none of its business.
  func mouse(at point: CGPoint) {
    guard point != mouse else { return }
    mouse = point
    moved = Date()
    guard place == .beside, !closed else { return }
    doze(false)
    look()
    let to = beside()
    if flight != nil { flight!.to = to; x.goal = to.x; y.goal = to.y } else { x.goal = to.x; y.goal = to.y }
    ticker.slow = false
    ticker.start()
    veilLater()
  }

  // The engine moved the real mouse, or wants to show something there.
  func go(to point: CGPoint, press: Bool = false, fly ms: Double? = nil, label: String = "") {
    guard !closed else { return }
    let first = place != .out
    if place == .home { let from = home(); x.jump(from.x); y.jump(from.y); onHome(false) }
    place = .out
    doze(false)
    if press { squeeze.jump(1); squeeze.goal = 0; ring() }
    if tag.text != label { tag.text = label; arrange() }
    let now = CACurrentMediaTime(), far = hypot(point.x - x.value, point.y - y.value)
    if calm { flight = nil; x.jump(point.x); y.jump(point.y) } else if let ms { flight = Flight(from: tip, to: point, now: now, seconds: ms / 1000) } else if flight != nil { flight!.to = point } else if first && far > 90 { flight = Flight(from: tip, to: point, now: now) } else {
      x.feel(0.17, 0.95); y.feel(0.17, 0.95) // right behind the mouse while that is being steered
    }
    x.goal = point.x
    y.goal = point.y
    look()
    ticker.slow = false
    ticker.start()
  }

  // The work is over, or the marks are gone.
  func back() {
    if !tag.text.isEmpty { tag.text = ""; arrange() }
    guard place == .out, !closed else { return }
    place = Settings.follows ? .beside : .home
    mouse = NSEvent.mouseLocation
    let to = place == .beside ? beside() : home()
    x.feel(0.25, 0.8); y.feel(0.25, 0.8)
    if calm || !shown { flight = nil; x.jump(to.x); y.jump(to.y); if place == .home { onHome(true) } } else { flight = Flight(from: tip, to: to, now: CACurrentMediaTime()) }
    x.goal = to.x; y.goal = to.y
    look()
    ticker.start()
    veilLater()
  }

  // It follows your mouse, or lives in the notch.
  func settle() {
    guard place != .out, !closed else { return }
    let was = place
    place = Settings.follows ? .beside : .home
    guard was != place || !panel.isVisible else { look(); return }
    if place == .beside {
      mouse = NSEvent.mouseLocation
      let from = home(), to = beside()
      onHome(true)
      if calm || was == .beside { x.jump(to.x); y.jump(to.y) } else { x.jump(from.x); y.jump(from.y); flight = Flight(from: from, to: to, now: CACurrentMediaTime()) }
      x.goal = to.x; y.goal = to.y
    } else { let to = home(); if !calm { flight = Flight(from: tip, to: to, now: CACurrentMediaTime()) }; x.goal = to.x; y.goal = to.y }
    look()
    ticker.start()
  }

  // ── One picture ──

  private var pose = Pose()
  private var speed = Spring(0, response: 0.3, damping: 1), side = Spring(1, response: 0.28, damping: 0.86), lean = Spring(0, response: 0.3, damping: 0.9), swell = CGFloat(1)
  private var squeeze = Spring(0, response: 0.22, damping: 0.55), think = Spring(0, response: 0.4, damping: 1), listen = Spring(0, response: 0.35, damping: 0.8), level = Spring(0, response: 0.12, damping: 1), exact = Spring(0, response: 0.3, damping: 0.8)
  private var blinking = 0.0, breathing = 0.0, asleep = false
  var mood = Mood.still { didSet {
    guard mood != oldValue else { return }
    think.goal = mood == .thinking ? 1 : 0
    listen.goal = mood == .listening ? 1 : 0
    if mood != .listening { level.goal = 0 }
    if mood != .still { doze(false) }
    look()
    if shown { ticker.start() }
  } }
  func hear(_ loud: Float) { guard mood == .listening else { return }; level.goal = CGFloat(loud); if shown { ticker.start() } }

  private func step(_ time: CGFloat) -> Bool {
    let before = tip, now = CACurrentMediaTime()
    var turn: CGFloat = 0
    if let flight {
      let at = flight.at(now)
      x.value = at.point.x; y.value = at.point.y
      swell = at.swell
      turn = -at.angle * 0.32
      if at.over {
        self.flight = nil
        swell = 1
        x.jump(flight.to.x); y.jump(flight.to.y)
        if place == .home { land() }
      }
    } else { x.step(time); y.step(time) }
    let vx = time > 0 ? (x.value - before.x) / time : 0, vy = time > 0 ? (y.value - before.y) / time : 0
    // How it moves: the pace of its legs, the side it looks to, a little lean.
    speed.goal = min(1, hypot(vx, vy) / 950)
    if place == .out { side.goal = 1 } else if abs(vx) > 90 { side.goal = vx > 0 ? -1 : 1 } else if hypot(vx, vy) < 12 { side.goal = way.left ? -1 : 1 }
    lean.goal = flight != nil ? 0 : max(-0.24, min(0.24, -vx / 5200))
    exact.goal = place == .out ? 1 : 0
    for spring in [\Buddy.speed, \.side, \.lean, \.squeeze, \.think, \.listen, \.level, \.exact] { self[keyPath: spring].step(time) }
    pose.phase += time * (1.1 + 2.6 * speed.value)
    if mood == .thinking { pose.beat += time * 0.42 }
    pose.pace = speed.value < 0.015 ? 0 : speed.value
    pose.face = side.value
    pose.lean = calm ? 0 : lean.value + turn
    pose.press = max(0, squeeze.value)
    pose.think = think.value
    pose.listen = listen.value
    pose.level = level.value
    pose.point = max(0, exact.value)
    let blink = (now - blinking) / 0.17, breath = (now - breathing) / 2.2
    pose.blink = asleep ? 1 : blink < 1 ? CGFloat(sin(Double.pi * blink)) : 0
    pose.breath = breath < 1 ? CGFloat(0.5 - 0.5 * cos(2 * Double.pi * breath)) : 0
    figure.set(pose)
    put()
    let travels = flight != nil || !x.still || !y.still || speed.value > 0.02 || squeeze.value > 0.01
    let alive = (mood != .still && !calm) || blink < 1 || breath < 1 || ![speed, side, lean, squeeze, think, listen, level, exact].allSatisfy(\.still)
    ticker.slow = !travels
    if !travels && !alive { idle() }
    return travels || alive
  }

  private func put() {
    let hot = figure.hot, own = view.frame.size
    var at = NSPoint(x: x.value - origin.x - hot.x * scale, y: y.value - origin.y - (44 - hot.y) * scale)
    if testing != nil { at.x = 2 - own.width } // tests stay off the screen, but for a hair
    // Swelling and the figure's size have to leave its tip where it is.
    let size = scale * swell
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    figure.root.position = CGPoint(x: origin.x + 22 * scale - (22 - hot.x) * (scale - size), y: origin.y + 22 * scale + (22 - hot.y) * (scale - size))
    figure.root.transform = CATransform3DMakeScale(size, size, 1)
    CATransaction.commit()
    if panel.frame.origin != at { panel.setFrameOrigin(at) }
  }

  // The figure's place in its window, with room for a word beside it.
  private var origin = CGPoint(x: Buddy.pad, y: Buddy.pad)
  private func arrange() {
    var size = NSSize(width: 44 * scale + 2 * Buddy.pad, height: 44 * scale + 2 * Buddy.pad)
    origin = CGPoint(x: Buddy.pad, y: Buddy.pad)
    if !tag.text.isEmpty {
      let word = tag.fit()
      let low = max(0, word.height - 14 * scale)
      size = NSSize(width: size.width + word.width + 8, height: size.height + low)
      origin.y += low
      tag.frame = NSRect(x: Buddy.pad + figure.reach.width * scale + (Settings.shape == .arrow ? 4 : 11), y: origin.y + 16 * scale - word.height, width: word.width, height: word.height)
    }
    tag.isHidden = tag.text.isEmpty
    panel.setContentSize(size)
    view.frame = NSRect(origin: .zero, size: size)
    put()
  }

  // A ring that runs outwards from a click.
  private func ring() {
    guard !calm, let layer = view.layer else { return }
    let ring = CAShapeLayer(), hot = figure.hot
    ring.path = CGPath(ellipseIn: CGRect(x: -9, y: -9, width: 18, height: 18), transform: nil)
    ring.position = CGPoint(x: origin.x + hot.x * scale, y: origin.y + (44 - hot.y) * scale)
    ring.fillColor = nil
    ring.strokeColor = Settings.tint.cg()
    ring.lineWidth = 2
    ring.opacity = 0
    layer.insertSublayer(ring, at: 0)
    let grow = CABasicAnimation(keyPath: "transform.scale"), fade = CABasicAnimation(keyPath: "opacity"), both = CAAnimationGroup()
    grow.fromValue = 0.4
    grow.toValue = 1.9
    fade.fromValue = 0.9
    fade.toValue = 0
    both.animations = [grow, fade]
    both.duration = 0.42
    both.timingFunction = CAMediaTimingFunction(name: .easeOut)
    CATransaction.begin()
    CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
    ring.add(both, forKey: "ring")
    CATransaction.commit()
  }

  // ── Coming and going ──

  private(set) var shown = false
  private var veiled = false

  // Is it to be seen now?
  private func look() {
    let on = !closed && (place == .out || (place == .home && flight != nil) || (place == .beside && !veiled && !covered(mouse)))
    guard on != shown else { return }
    shown = on
    if on { put(); panel.present("pointer") }
    NSAnimationContext.runAnimationGroup({ $0.duration = on ? 0.14 : 0.18; panel.animator().alphaValue = on ? 1 : 0 }, completionHandler: { [weak self] in if let self, !self.shown { self.panel.orderOut(nil); self.ticker.stop() } })
  }

  private func land() { look(); onHome(true) }

  // Out of the way of films, and gone when macOS hides the mouse pointer. The mouse says when
  // to look: a few times after it has come to rest, then rarely.
  private var veil: Timer?, checks = 0
  private func veilLater() { checks = 0; if veil == nil { schedule(0.7) } }
  private func schedule(_ seconds: Double) {
    veil?.invalidate()
    let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in self?.unveil() }
    timer.tolerance = seconds * 0.4
    RunLoop.main.add(timer, forMode: .common)
    veil = timer
  }
  private func unveil() {
    veil = nil
    guard place == .beside, !closed else { return }
    let still = Date().timeIntervalSince(moved)
    cast(still)
    checks += 1
    schedule(checks < 8 ? 0.8 : 4)
  }
  func check() { if place == .beside && !closed { checks = 0; cast(Date().timeIntervalSince(moved)); veilLater() } }
  private var full = false
  private func cast(_ still: Double) {
    if checks == 0 || checks == 4 || checks % 15 == 0 { full = Buddy.fullScreen(Displays.at(mouse) ?? .zero) } // the slower question, asked less often
    veiled = testing == nil && Veil.hides(cursorShown: Buddy.cursorShown, fullScreen: full, playing: full && Buddy.playing, still: still)
    look()
  }

  // Not in Swift's headers any more, but every Mac still has it.
  private static let shows: (@convention(c) () -> UInt32)? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGCursorIsVisible").map { unsafeBitCast($0, to: (@convention(c) () -> UInt32).self) }
  static var cursorShown: Bool { shows.map { $0() != 0 } ?? true }
  // Something keeps the display awake: a film, a call, a game.
  private static var playing: Bool {
    var all: Unmanaged<CFDictionary>?
    guard IOPMCopyAssertionsStatus(&all) == kIOReturnSuccess, let status = all?.takeRetainedValue() as? [String: Int] else { return false }
    return (status["PreventUserIdleDisplaySleep"] ?? 0) > 0 || (status["NoDisplaySleepAssertion"] ?? 0) > 0
  }
  static func fullScreen(_ display: CGRect) -> Bool {
    guard testing == nil, let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, front != getpid(),
          let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
    for window in list where window[kCGWindowOwnerPID as String] as? pid_t == front && window[kCGWindowLayer as String] as? Int == 0 {
      guard let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { continue }
      if frame.width >= display.width - 1 && frame.height >= display.height - 40 && frame.minY <= 40 && frame.minX == display.minX { return true }
    }
    return false
  }

  // ── Being alive ──

  private var life: Timer?
  private static let lively = testing == nil || ProcessInfo.processInfo.environment["GLIDE_QA_MOUSE"] != nil
  private func idle() {
    guard life == nil, !asleep, !calm, shown, Settings.shape != .arrow, Buddy.lively else { return }
    let still = Date().timeIntervalSince(moved)
    // After a minute and a half it falls asleep, and then nothing runs at all.
    if still > 90 { doze(true); return }
    let timer = Timer(timeInterval: Double.random(in: 3.4...7), repeats: false) { [weak self] _ in
      guard let self else { return }
      self.life = nil
      guard self.shown, self.mood == .still else { return }
      if Bool.random() || self.breathing == 0 { self.breathing = CACurrentMediaTime() }
      self.blinking = CACurrentMediaTime() + 0.05
      self.ticker.start()
    }
    timer.tolerance = 1
    RunLoop.main.add(timer, forMode: .common)
    life = timer
  }
  private func doze(_ on: Bool) {
    guard asleep != on else { return }
    asleep = on
    life?.invalidate()
    life = nil
    if shown { ticker.start() }
  }

  func close() {
    closed = true
    veil?.invalidate()
    life?.invalidate()
    ticker.stop()
    panel.orderOut(nil)
  }

  // Tests: a pose that stays, and numbers.
  func stage(_ message: [String: Any]) {
    if let at = message["mouse"] as? [Double], at.count == 2 { mouse(at: CGPoint(x: at[0], y: at[1])) }
    if message["where"] != nil { FileHandle.standardError.write(Data("pointer at \(Int(x.value)) \(Int(y.value)) goal \(Int(x.goal)) \(Int(y.goal)) \(place) shown \(shown) ticking \(ticker.on)\n".utf8)) }
  }
}

// A word at the pointer while it shows you something.
private final class Tag: NSView {
  private let label = NSTextField(wrappingLabelWithString: "")
  init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.backgroundColor = CGColor(gray: 0.04, alpha: 0.96)
    layer?.cornerCurve = .continuous
    layer?.borderColor = CGColor(gray: 1, alpha: 0.14)
    layer?.borderWidth = 0.5
    label.font = .systemFont(ofSize: 13, weight: .medium)
    label.textColor = Ink.first
    label.isSelectable = false
    label.maximumNumberOfLines = 3
    addSubview(label)
  }
  required init?(coder: NSCoder) { nil }
  var text = "" { didSet { label.stringValue = text } }
  func fit() -> NSSize {
    let size = label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: 240, height: 100))
    label.frame = NSRect(x: 11, y: 7, width: ceil(size.width), height: ceil(size.height))
    layer?.cornerRadius = min(15, (ceil(size.height) + 14) / 2)
    return NSSize(width: ceil(size.width) + 22, height: ceil(size.height) + 14)
  }
}
