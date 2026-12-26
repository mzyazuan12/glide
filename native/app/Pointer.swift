// Glide's pointer: where the figure on its small stage is, and what it is told. It goes with
// your mouse, flies to where the work is, stays there while it shows you something, and
// comes back. It never takes a click.
//
// Nothing runs while your mouse rests: a movement of the mouse starts the pictures
// and they end when everything has come to a stop.

import AppKit
import IOKit.pwr_mgt
import simd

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

  private let panel = BubblePanel.clear(NSSize(width: 100, height: 100))
  private let view = NSView()
  private var stage: StageLayer?                // only while it is to be seen
  private var who = Settings.shape.performer(), coat = Settings.look(Settings.shape)
  private let tag = Tag()
  static func unit(_ shape: Shape, _ size: Int) -> CGFloat { shape.units[min(2, max(0, size))] }
  private var unit = CGFloat(62)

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
    unit = Buddy.unit(who.shape, Settings.size)
    arrange()
    if Settings.follows { place = .beside; mouse = NSEvent.mouseLocation; let to = beside(); jump(to); greets = true }
  }

  // The colour, the shape or the size was changed.
  func dress() {
    let shape = Settings.shape
    if who.shape != shape { who = shape.performer(); wide.jump(place == .out ? 1 : 0); greets = true }
    coat = Settings.look(shape)
    unit = Buddy.unit(shape, Settings.size)
    arrange()
    if place == .beside { goal(beside()) }
    if shown { ticker.start() }
  }

  // ── Where it is ──

  // The exact place it stands for: a spring on its way after a goal that is itself on its
  // way, so that somebody with legs gets going and does not shoot off.
  private var x = Spring(0, response: 0.25, damping: 0.8), y = Spring(0, response: 0.25, damping: 0.8)
  private var leadX = Spring(0, response: 0.24, damping: 1), leadY = Spring(0, response: 0.24, damping: 1)
  private var flight: Flight?
  private var way = Beside()
  private(set) var mouse = CGPoint.zero
  private var moved = Date.distantPast
  var tip: CGPoint { CGPoint(x: x.value, y: y.value) }
  private var walks: Bool { !who.shape.plain && place == .beside }
  private lazy var ticker = Ticker(view) { [weak self] time in self?.step(time) ?? false }
  private static let cursor = CGFloat(min(4, max(1, UserDefaults(suiteName: "com.apple.universalaccess")?.double(forKey: "mouseDriverCursorSize") ?? 1)))
  private var reach: CGSize { CGSize(width: who.reach.width * unit, height: who.reach.height * unit) }

  private func beside() -> CGPoint {
    way.tip(mouse: mouse, size: reach, screen: Displays.at(mouse) ?? .zero, cursor: Buddy.cursor, near: who.shape.plain ? nil : x.value + reach.width / 2)
  }
  private func jump(_ to: CGPoint) { flight = nil; x.jump(to.x); y.jump(to.y); leadX.jump(to.x); leadY.jump(to.y) }
  private func goal(_ to: CGPoint) {
    if flight != nil { flight!.to = to }
    if walks { leadX.goal = to.x; leadY.goal = to.y } else { leadX.jump(to.x); leadY.jump(to.y); x.goal = to.x; y.goal = to.y }
  }

  // Your mouse moved. While it works, that is none of its business.
  func mouse(at point: CGPoint) {
    guard point != mouse else { return }
    mouse = point
    moved = Date()
    guard place == .beside, !closed else { return }
    // A mouse says many times between two pictures where it is; the last word counts.
    if ticker.on && shown { heard = true; ticker.slow = frugal } else { follow() }
  }
  private var heard = false
  private func follow() {
    heard = false
    guard place == .beside, !closed else { return }
    let point = mouse
    veiled = false // whoever moves the mouse sees it at once
    rest()
    look()
    let to = beside()
    // Somebody with legs does not get up for every little thing: it looks after your mouse,
    // and only comes along when that goes away or gets too close.
    let sits = walks && flight == nil && x.still && y.still && leadX.still && leadY.still
    let own = CGRect(x: x.value - 8, y: y.value - reach.height - 8, width: reach.width + 16, height: reach.height + 22)
    if !sits || hypot(to.x - x.value, to.y - y.value) > unit * 0.6 || own.contains(point) { goal(to) }
    if walks { x.feel(0.26, 0.86); y.feel(0.26, 0.86) }
    ticker.slow = frugal
    if shown { ticker.start() }
    veilLater()
  }

  // The engine moved the real mouse, or wants to show something there.
  func go(to point: CGPoint, press: Bool = false, fly ms: Double? = nil, label: String = "") {
    guard !closed else { return }
    let first = place != .out
    if place == .home { jump(home()); leaves = CACurrentMediaTime(); onHome(false) }
    place = .out
    greets = false
    rest()
    if press { who.play(.press) }
    if tag.text != label { tag.text = label; arrange() }
    let now = CACurrentMediaTime(), far = hypot(point.x - x.value, point.y - y.value)
    if calm { jump(point) } else if let ms { flight = Flight(from: tip, to: point, now: now, seconds: ms / 1000) } else if flight != nil { flight!.to = point } else if first && far > 90 { flight = Flight(from: tip, to: point, now: now) } else {
      x.feel(0.17, 0.95); y.feel(0.17, 0.95) // right behind the mouse while that is being steered
    }
    goal(point)
    look()
    ticker.slow = frugal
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
    if calm || !shown { jump(to); if place == .home { onHome(true) } } else { flight = Flight(from: tip, to: to, now: CACurrentMediaTime()) }
    goal(to)
    look()
    ticker.start()
    veilLater()
  }

  // How it ended: a happy moment, or a sad one. It waits until it is back at your side.
  func end(done: Bool) { guard !closed else { return }; after = done ? .done : .failed; if shown { ticker.start() } }
  private var after: Act?, greets = false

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
      if calm || was == .beside { jump(to) } else { jump(from); leaves = CACurrentMediaTime(); flight = Flight(from: from, to: to, now: CACurrentMediaTime()) }
      goal(to)
      greets = true
    } else { let to = home(); if !calm && shown { flight = Flight(from: tip, to: to, now: CACurrentMediaTime()) } else { jump(to) }; goal(to) }
    look()
    ticker.start()
  }

  // ── One picture ──

  private var wide = Sway(0, 0.26, 0.85)        // from where it stands beside the mouse to where it stands at work
  private var pace = V2(), leaves = -9.0, small = CGFloat(1)
  private var asleep = false, owed: Float = 0, between = false
  private var level: Float = 0
  // On a Mac that saves its battery half the pictures have to do, and it stays quiet.
  private var frugal: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
  var mood = Mood.still { didSet {
    guard mood != oldValue else { return }
    if mood == .listening { voice = Date() } else { level = 0 }
    if mood != .still { rest() }
    look()
    if shown { ticker.start() }
  } }
  // In voice mode the microphone is open all day. So it listens while there is a voice, and for
  // a moment after it, and then sits there like always; the next word has its attention again.
  private var voice = Date.distantPast
  private var hears: Bool { mood == .listening && Date().timeIntervalSince(voice) < 4 }
  func hear(_ loud: Float) {
    guard mood == .listening else { return }
    level = loud
    if loud > 0.2 { if !hears { rest() }; voice = Date() }
    if shown && hears { ticker.start() }
  }

  private func step(_ time: CGFloat) -> Bool {
    if heard { follow() }
    let before = tip, now = CACurrentMediaTime(), t = Float(min(time, 0.1))
    small = 1
    if let flight {
      let at = flight.at(now), part = min(1, max(0, (now - flight.begun) / flight.seconds))
      x.value = at.point.x; y.value = at.point.y
      if place == .home { small = 1 - 0.68 * CGFloat(part * part * part) } // it dives into the notch
      if at.over {
        jump(flight.to)
        if place == .home { land() }
      }
    } else {
      if walks { leadX.step(time); leadY.step(time); x.goal = leadX.value; y.goal = leadY.value }
      x.step(time); y.step(time)
    }
    if now - leaves < 0.36 { small = min(small, 0.32 + 0.68 * CGFloat(ramp(0, 0.34, Float(now - leaves)))) }
    let travels = flight != nil || !x.still || !y.still || (walks && !(leadX.still && leadY.still))
    let v = t > 0 ? V2(Float(x.value - before.x), Float(y.value - before.y)) / t : V2()
    pace += (v - pace) * ease(t, 0.022)
    if !travels && simd_length(pace) < 4 { pace = V2() }
    wide.to(place == .out ? 1 : 0, t)
    if calm { wide.jump(place == .out ? 1 : 0) }

    var cue = Cue()
    cue.carried = pace
    cue.unit = Float(unit)
    cue.works = place == .out
    cue.listens = hears
    cue.thinks = mood == .thinking
    cue.level = level
    cue.asleep = asleep
    cue.calm = calm
    cue.side = place == .out || !way.left ? -1 : 1
    let feet = simd_mix(who.stands, who.working, V2(repeating: wide.value)), head = feet + V2(0, who.shape.plain ? 0 : 0.62)
    let eyes = V2(Float(x.value), Float(y.value)) + head * Float(unit)
    cue.heads = flight.map { V2(Float($0.to.x - x.value), Float($0.to.y - y.value)) } ?? V2(Float(x.goal - x.value), Float(y.goal - y.value))
    cue.look = place == .beside ? V2(Float(mouse.x), Float(mouse.y)) - eyes : V2(Float(x.value), Float(y.value)) - eyes
    // Something is over, or it has just come: as soon as it stands.
    if !travels && place == .beside && who.act == nil {
      if greets { greets = false; who.play(.greet) } else if let act = after { after = nil; who.play(act) }
    }
    if place == .home { greets = false; after = nil }

    // On its way it is moved with every tick and drawn with every second one, as animators do it:
    // drawing it costs five times as much as moving it.
    put(travels, before: { hot, sight in who.prepare(sight, hot: hot) })
    owed += t
    between = travels && !between && !who.smooth
    if !between {
      who.step(owed, cue)
      owed = 0
      if who.fresh { picture() }
    }

    let alive = !who.still || !wide.still || ((mood == .thinking || hears) && !calm) || simd_length(pace) > 0
    ticker.slow = frugal || (!travels && who.act == nil && who.bits.still)
    if !travels && !alive { idle() }
    return travels || alive
  }

  // The window is larger than the figure, which goes about in it; only when it gets to the edge
  // the window is moved after it. Moving a window for every picture would cost more than the
  // figure itself. What is left over from whole pixels is drawn once it has come to rest, so
  // that the tip is where it says it is, exactly.
  private var spot = V2(), sight = Sight(size: CGSize(width: 1, height: 1), scale: 2, unit: 1, middle: V2()), corner = CGPoint.zero
  private static let yard: CGFloat = 170
  private func put(_ travels: Bool = false, before: (V2, Sight) -> Void = { _, _ in }) {
    let sharp = panel.backingScaleFactor
    var want = CGPoint(x: x.value - hot.x, y: y.value - hot.y)
    if let square = who.square(Float(unit * small), sharp) { // from square to square: those of the screen, or at work those that end at the place itself
      let one = CGFloat(square) / sharp, from = place == .out ? flight?.to ?? CGPoint(x: x.goal, y: y.goal) : .zero
      want = CGPoint(x: from.x + ((x.value - from.x) / one).rounded() * one - hot.x, y: from.y + ((y.value - from.y) / one).rounded() * one - hot.y)
    }
    let at = CGPoint(x: (want.x * sharp).rounded() / sharp, y: (want.y * sharp).rounded() / sharp)
    spot = V2(Float(hot.x), Float(hot.y)) + (travels ? V2() : V2(Float(want.x - at.x), Float(want.y - at.y)))
    let one = Float(unit * small)
    sight = Sight(size: canvas, scale: sharp, unit: one, middle: spot + simd_mix(who.stands, who.working, V2(repeating: wide.value)) * one)
    before(spot, sight)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if at.x < corner.x || at.y < corner.y || at.x + whole.width > corner.x + view.frame.width || at.y + whole.height > corner.y + view.frame.height {
      // A little ahead of where it is going.
      let ahead = CGPoint(x: max(-1, min(1, CGFloat(pace.x) / 900)) * Buddy.yard * 0.8, y: max(-1, min(1, CGFloat(pace.y) / 900)) * Buddy.yard * 0.8)
      corner = CGPoint(x: (at.x - Buddy.yard + ahead.x).rounded(), y: (at.y - Buddy.yard + ahead.y).rounded())
      panel.setFrameOrigin(testing == nil ? corner : CGPoint(x: 2 - view.frame.width, y: corner.y)) // tests stay off the screen, but for a hair
    }
    stage?.position = CGPoint(x: at.x - corner.x, y: at.y - corner.y)
    if !tag.isHidden { tag.setFrameOrigin(CGPoint(x: at.x - corner.x + word.x, y: at.y - corner.y + word.y)) }
    CATransaction.commit()
  }
  private func picture() { stage?.draw(sight) { [who, coat] in who.paint($0, coat) } }

  // The exact place in its picture, with room around it for what flies about; and a word beside it.
  private var hot = CGPoint.zero, canvas = CGSize(width: 10, height: 10), whole = CGSize.zero, word = CGPoint.zero
  private func arrange() {
    let room = who.room, left = ceil(CGFloat(room.x) * unit), right = ceil(CGFloat(room.y) * unit), up = ceil(CGFloat(room.z) * unit), down = ceil(CGFloat(room.w) * unit)
    canvas = CGSize(width: left + right, height: up + down)
    hot = CGPoint(x: left, y: down)
    whole = canvas
    if !tag.text.isEmpty {
      let size = tag.fit()
      word = CGPoint(x: hot.x + (who.shape.plain ? reach.width + 4 : 1.62 * unit), y: max(0, hot.y - 0.30 * unit - size.height))
      tag.setFrameSize(size)
      whole.width = max(whole.width, word.x + size.width + 4)
    }
    tag.isHidden = tag.text.isEmpty
    let size = NSSize(width: whole.width + 2 * Buddy.yard, height: whole.height + 2 * Buddy.yard)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    panel.setContentSize(size)
    view.frame = NSRect(origin: .zero, size: size)
    stage?.bounds = CGRect(origin: .zero, size: canvas)
    corner.x = .infinity // it finds its place anew
    put()
    CATransaction.commit()
    if shown { picture() }
  }

  // ── Coming and going ──

  private(set) var shown = false
  private var veiled = false, strike: Timer?

  // Is it to be seen now?
  private func look() {
    let on = !closed && (place == .out || (place == .home && flight != nil) || (place == .beside && !veiled && !covered(mouse)))
    guard on != shown else { return }
    shown = on
    if on {
      strike?.invalidate()
      if stage == nil { let made = StageLayer(); made.bounds = CGRect(origin: .zero, size: canvas); view.layer?.insertSublayer(made, at: 0); stage = made }
      put()
      panel.present("pointer")
      ticker.start()
    }
    NSAnimationContext.runAnimationGroup({ $0.duration = on ? 0.14 : 0.18; panel.animator().alphaValue = on ? 1 : 0 }, completionHandler: { [weak self] in if let self, !self.shown { self.panel.orderOut(nil); self.ticker.stop(); self.strikeLater() } })
  }
  // Out of sight it needs no memory either; but it may only be behind something of Glide's own for a moment.
  private func strikeLater() {
    strike?.invalidate()
    let timer = Timer(timeInterval: place == .home ? 0.5 : 8, repeats: false) { [weak self] _ in guard let self, !self.shown else { return }; self.stage?.removeFromSuperlayer(); self.stage = nil; self.who = self.who.shape.performer() }
    timer.tolerance = 1
    RunLoop.main.add(timer, forMode: .common)
    strike = timer
  }

  private func land() { look(); onHome(true) }

  // Out of the way of films. The mouse says when to look: a few times after it has come to
  // rest, then rarely.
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
  private var full = false, asking = false
  private func cast(_ still: Double) {
    // The slower question, asked less often and not on this thread: another app has to answer it.
    if testing == nil, !asking, checks == 0 || checks == 4 || checks % 15 == 0 {
      asking = true
      let display = Displays.at(mouse) ?? .zero
      DispatchQueue.global(qos: .utility).async { [weak self] in
        let full = Buddy.fullScreen(display)
        DispatchQueue.main.async { guard let self else { return }; self.asking = false; if full != self.full { self.full = full; self.cast(Date().timeIntervalSince(self.moved)) } }
      }
    }
    veiled = testing == nil && Veil.hides(fullScreen: full, playing: full && Buddy.playing, still: still)
    look()
  }

  // Something keeps the display awake: a film, a call, a game.
  private static var playing: Bool {
    var all: Unmanaged<CFDictionary>?
    guard IOPMCopyAssertionsStatus(&all) == kIOReturnSuccess, let status = all?.takeRetainedValue() as? [String: Int] else { return false }
    return (status["PreventUserIdleDisplaySleep"] ?? 0) > 0 || (status["NoDisplaySleepAssertion"] ?? 0) > 0
  }
  // The window in front has this display to itself. On one with a camera such a window can end
  // below it, and is then as large as one that was only made as large as possible: that one
  // is asked which of the two it is.
  static func fullScreen(_ display: CGRect) -> Bool {
    guard testing == nil, let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, front != getpid(),
          let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
    let top = (Displays.all.first?.maxY ?? display.maxY) - display.maxY // windows count from the upper left of the main display
    var close = false
    for window in list where window[kCGWindowOwnerPID as String] as? pid_t == front && window[kCGWindowLayer as String] as? Int == 0 {
      guard let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
            frame.width >= display.width - 1, abs(frame.minX - display.minX) < 1 else { continue }
      if frame.height >= display.height - 1 { return true }
      if frame.height >= display.height - 40, abs(frame.maxY - top - display.height) < 1 { close = true }
    }
    guard close, AXIsProcessTrusted() else { return false }
    let app = AXUIElementCreateApplication(front)
    AXUIElementSetMessagingTimeout(app, 0.1)
    var window: AnyObject?, whole: AnyObject?
    guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success, let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return false }
    AXUIElementSetMessagingTimeout(window as! AXUIElement, 0.1) // it does not take over the limit of its app
    return AXUIElementCopyAttributeValue(window as! AXUIElement, "AXFullScreen" as CFString, &whole) == .success && whole as? Bool == true
  }

  // ── Being alive ──

  // It does something small now and then, less and less often, and after a minute and a half
  // it falls asleep. In between nothing runs at all.
  private var life: Timer?, bored = 0, stirred = Date()
  private static let lively = testing == nil || ProcessInfo.processInfo.environment["GLIDE_QA_MOUSE"] != nil
  private func idle() {
    guard life == nil, !asleep, shown, place == .beside, mood != .thinking, !hears, Buddy.lively else { return }
    let still = Date().timeIntervalSince(stirred)
    let timer = Timer(timeInterval: still > 78 ? 12 : Double.random(in: 5...8) * (1 + 0.45 * Double(bored)), repeats: false) { [weak self] _ in
      guard let self else { return }
      self.life = nil
      guard self.shown, self.mood != .thinking, !self.hears, self.place == .beside else { return }
      if Date().timeIntervalSince(self.stirred) > 88 { self.asleep = true } else if !calm && !self.frugal { self.bored += 1; self.who.play(.idle) } else { self.bored += 1; self.idle(); return }
      self.ticker.start()
    }
    timer.tolerance = 1
    RunLoop.main.add(timer, forMode: .common)
    life = timer
  }
  // Something happens: it is awake.
  private func rest() {
    bored = 0
    stirred = Date()
    life?.invalidate()
    life = nil
    guard asleep else { return }
    asleep = false
    who.play(.wake)
    if shown { ticker.start() }
  }

  func close() {
    closed = true
    veil?.invalidate()
    life?.invalidate()
    strike?.invalidate()
    ticker.stop()
    panel.orderOut(nil)
  }

  // Tests: what it does, and numbers.
  func stage(_ message: [String: Any]) {
    if let at = message["mouse"] as? [Double], at.count == 2 { mouse(at: CGPoint(x: at[0], y: at[1])) }
    if let act = message["act"] as? String { if act == "sleep" { asleep = true } else if let end = ["done": true, "failed": false][act] { end ? self.end(done: true) : self.end(done: false) } else if let act = Act(rawValue: act) { who.play(act) }; if shown { ticker.start() } }
    if message["where"] != nil { FileHandle.standardError.write(Data("pointer at \(Int(x.value.rounded())) \(Int(y.value.rounded())) goal \(Int(leadX.goal.rounded())) \(Int(leadY.goal.rounded())) \(place) shown \(shown) at \(Int(((stage?.position.x ?? 0) + hot.x).rounded())) \(Int(((stage?.position.y ?? 0) + hot.y).rounded())) ticking \(ticker.on) stage \(stage != nil)\n".utf8)) }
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
