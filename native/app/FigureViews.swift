// The figures inside Glide's own pages: a picture that comes alive under your mouse, and
// the stage on the Look page, where one can turn it round.

import AppKit
import simd
import SwiftUI

// Somebody on a stage of its own, looked after for as long as something moves.
final class Scene {
  let view = StageView(frame: .zero)
  let who: Performer
  var look: Palette, cue = Cue(), sight = Sight(size: .zero, scale: 2, unit: 1, middle: V2()), hot = V2()
  var before: (Float) -> Bool = { _ in false } // what changes for the next picture; true: go on
  private lazy var ticker = Ticker(view) { [weak self] time in self?.step(Float(min(time, 0.1))) ?? false }
  init(_ who: Performer, _ look: Palette) { self.who = who; self.look = look }
  func go() { ticker.start() }
  func stop() { ticker.stop() }
  private func step(_ t: Float) -> Bool {
    guard view.window?.isVisible == true, view.frame.width > 4 else { return false }
    let more = before(t)
    sight.size = view.frame.size
    sight.scale = view.sharp
    cue.unit = sight.unit
    cue.calm = calm
    who.prepare(sight, hot: hot)
    who.step(t, cue)
    view.draw(sight) { [who, look] in who.paint($0, look) }
    return more || !who.still
  }
}

// ── A figure somewhere in a page ─────────────────────────────────────────

// `run`: it moves; otherwise it is a picture that costs nothing. `point`: only the arrow it holds.
struct FigureView: NSViewRepresentable {
  var shape = Settings.shape, look: Palette?, size: CGFloat = 44, run = false, point = false
  final class Stand: Sheet {
    var picture = CALayer(), scene: Scene?, shown = ""
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { if window == nil { live(false, .arrow, Palette.jewels[0], 1) } }
    func live(_ on: Bool, _ shape: Shape, _ look: Palette, _ size: CGFloat) {
      if on, scene == nil, window != nil {
        let made = Scene(shape.performer(), look)
        // More room than the button has, for what flies about.
        made.view.frame = NSRect(x: -size * 0.3, y: -size * 0.5, width: size * 1.6, height: size * 1.8)
        var sight = Sight(size: CGSize(width: size, height: size), scale: 2, unit: 1, middle: V2())
        made.who.frame(&sight)
        sight.middle += V2(Float(size * 0.3), Float(size * 0.3))
        made.sight = sight
        made.hot = sight.middle - made.who.stands * sight.unit
        made.cue.look = V2(-14, 8)
        made.cue.unit = sight.unit
        made.who.settle(made.cue, 1.4)
        made.who.play(shape.plain ? .idle : .greet)
        addSubview(made.view)
        scene = made
        made.go()
        CATransaction.begin(); CATransaction.setDisableActions(true); picture.opacity = 0; CATransaction.commit()
      } else if !on, let old = scene {
        scene = nil
        old.stop()
        old.view.removeFromSuperview()
        CATransaction.begin(); CATransaction.setDisableActions(true); picture.opacity = 1; CATransaction.commit()
      }
      scene?.look = look
    }
  }
  func makeNSView(context: Context) -> Stand {
    let view = Stand()
    view.wantsLayer = true
    view.layer?.masksToBounds = false
    view.picture.contentsGravity = .resizeAspect
    view.picture.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
    view.layer?.addSublayer(view.picture)
    return view
  }
  func updateNSView(_ view: Stand, context: Context) {
    let coat = look ?? Settings.look(shape), who = point && !shape.plain ? .arrow : shape, wears = point && !shape.plain ? Palette.own(.arrow, coat.show[0]).lent(coat) : coat
    let name = "\(who.rawValue) \(wears.id) \(wears.show[0].hex) \(size) \(point)"
    if view.shown != name {
      view.shown = name
      let sharp: CGFloat = who == .cat ? 2 : 3 // squares stay squares
      view.picture.contentsScale = sharp
      view.picture.minificationFilter = who == .cat ? .nearest : .linear
      view.picture.magnificationFilter = who == .cat ? .nearest : .linear
      view.picture.contents = Portrait.of(who, wears, size: size, scale: sharp, close: point && !shape.plain ? true : false)
    }
    view.picture.frame = CGRect(x: 0, y: 0, width: size, height: size)
    view.live(run && !calm, who, wears, size)
  }
  func sizeThatFits(_ proposal: ProposedViewSize, nsView: Stand, context: Context) -> CGSize? { CGSize(width: size, height: size) }
}

// ── The stage on the Look page ───────────────────────────────────────────

struct Play: Equatable {
  enum Kind: String, CaseIterable { case walk = "Follow", listen = "Listen", think = "Think", tap = "Click", done = "Done", failed = "Oops", sleep = "Sleep" }
  var kind = Kind.walk, number = 0
}

struct Preview: NSViewRepresentable {
  let shape: Shape, look: Palette, size: Int, play: Play

  final class Ground: Sheet {
    private var scene: Scene?, play = Play(), shows: Play.Kind?, since: Float = 0, bored: Float = 0, taps = 0
    private let back = CAGradientLayer(), light = CAGradientLayer()
    private var spin = Sway(0, 0.5, 0.75), drag = false, thrown: Float = 0, hand: CGPoint?, size = Sway(1, 0.3, 0.7), works = Sway(0, 0.26, 0.85), pressed = CGPoint.zero, far: CGFloat = 0

    override init(frame: NSRect) {
      super.init(frame: frame)
      wantsLayer = true
      layer?.cornerRadius = 18
      layer?.cornerCurve = .continuous
      layer?.masksToBounds = true
      back.startPoint = CGPoint(x: 0.5, y: 0); back.endPoint = CGPoint(x: 0.5, y: 1)
      back.locations = [0, 0.62, 0.70, 1]
      light.type = .radial
      light.startPoint = CGPoint(x: 0.5, y: 0.42); light.endPoint = CGPoint(x: 0.98, y: 1.2)
      light.colors = [CGColor(gray: 1, alpha: 0.60), CGColor(gray: 1, alpha: 0)]
      for one in [back, light] { one.actions = ["bounds": NSNull(), "position": NSNull()]; layer?.addSublayer(one) }
      setAccessibilityLabel("Preview. Drag to turn it round.")
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
      super.layout()
      back.frame = bounds; light.frame = bounds
      scene?.view.frame = bounds
      wake()
    }
    override func viewDidMoveToWindow() { if window == nil { scene?.stop(); scene?.view.removeFromSuperview(); scene = nil } }
    private func wake() { bored = 0; if window != nil { scene?.go() } }

    func dress(_ shape: Shape, _ look: Palette, _ size: Int, _ play: Play) {
      if scene?.who.shape != shape {
        scene?.stop()
        scene?.view.removeFromSuperview()
        let made = Scene(shape.performer(), look)
        made.before = { [weak self] time in self?.next(time) ?? false }
        made.view.frame = bounds
        addSubview(made.view)
        scene = made
        shows = nil
        spin.jump(0)
        made.who.play(.greet)
      }
      // A room in a paler shade of what stands in it.
      let main = look.show[0], base = main.mixed(Tint(0.90, 0.90, 0.91), 0.80)
      let wall = base.mixed(Tint(1, 1, 1), 0.34), floor = base.mixed(Tint(1, 1, 1), 0.10)
      back.colors = [wall.mixed(base, 0.5).cg(), wall.cg(), floor.cg(), floor.darker(0.93).cg()]
      scene?.look = look
      self.size.goal = [0.78, 1, 1.22][min(2, max(0, size))]
      if self.play != play { self.play = play; shows = play.kind; since = 0; taps = 0; begin() }
      wake()
    }
    private func begin() {
      guard let who = scene?.who else { return }
      switch play.kind {
      case .done: who.play(.done); shows = nil
      case .failed: who.play(.failed); shows = nil
      default: break
      }
    }

    private func next(_ t: Float) -> Bool {
      guard let scene else { return false }
      let who = scene.who, w = Float(bounds.width), h = Float(bounds.height)
      size.step(t)
      // Turned by hand it goes on for a while, and then comes round to the front again.
      if !drag {
        if abs(thrown) > 0.3 { spin.jump(spin.value + thrown * t); thrown *= exp(-2.6 * t); bored = 0 } else { thrown = 0; if spin.value != 0 && bored > 1.1 { let front = (spin.value / (2 * .pi)).rounded() * 2 * .pi; spin.to(front, t); if spin.still { spin.jump(0) } } }
      }
      since += t; bored += t
      var cue = Cue()
      cue.turned = spin.value
      switch shows {
      case .walk: cue.carried = since < 1.9 ? V2(-330 * ramp(0, 0.35, since) * (1 - ramp(1.6, 1.85, since)), 0) : V2(); if since > 2.2 { shows = nil }
      case .listen: cue.listens = true; cue.level = max(0, sin(since * 8.3) * sin(since * 2.9 + 0.6)) * 0.95; if since > 3.6 { shows = nil }
      case .think: cue.thinks = true; if since > 3.6 { shows = nil }
      case .tap: cue.works = true; for (i, at) in [Float(0.75), 1.45].enumerated() where taps == i && since > at { taps += 1; who.play(.press) }; if since > 2.5 { shows = nil }
      case .sleep: cue.asleep = true; if since > 6 { shows = nil; who.play(.wake) }
      default: break
      }
      if shows != nil { bored = 0 } else if bored > 3.5 && who.act == nil && !calm { bored = 1.2; who.play(.idle) }
      works.to(cue.works ? 1 : 0, t)
      let arrow = who.shape.plain, unit = (arrow ? 104 : who.shape == .cat ? 96 : 124) * size.value
      // Where it stands: in the middle of the room, on the floor.
      let feet = V2(w / 2 - (arrow ? 0.36 * unit : -0.02 * unit + 0), arrow ? h * 0.56 + 0.44 * unit : 50)
      scene.sight.unit = unit
      scene.sight.middle = feet + (arrow ? V2() : V2(0.18, 0.05) * unit * works.value)
      scene.hot = scene.sight.middle - simd_mix(who.stands, who.working, V2(repeating: works.value)) * unit
      let head = scene.sight.middle + V2(0, arrow ? 0 : 0.62 * unit)
      cue.look = hand.map { V2(Float($0.x), h - Float($0.y)) - head } ?? V2(-22, 14)
      scene.cue = cue
      return shows != nil || drag || thrown != 0 || !spin.still || spin.value != 0 || !size.still || !works.still || bored < 9 || !calm
    }

    // ── Your hand ──
    override func updateTrackingAreas() { trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)) }
    override func mouseMoved(with event: NSEvent) { hand = convert(event.locationInWindow, from: nil); wake() }
    override func mouseExited(with event: NSEvent) { hand = nil }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point).map { _ in self } }
    override func mouseDown(with event: NSEvent) { drag = true; thrown = 0; far = 0; pressed = convert(event.locationInWindow, from: nil); wake() }
    override func mouseDragged(with event: NSEvent) {
      far += abs(event.deltaX) + abs(event.deltaY)
      spin.jump(spin.value + Float(event.deltaX) * 0.012)
      thrown = thrown * 0.6 + Float(event.deltaX) * 0.012 * 60 * 0.4
      hand = convert(event.locationInWindow, from: nil)
      wake()
    }
    override func mouseUp(with event: NSEvent) { drag = false; if far < 4 { thrown = 0; let who = scene?.who; who?.play([Act.done, .greet, .idle][Int.random(in: 0...2)]) }; wake() }
  }
  func makeNSView(context: Context) -> Ground { Ground(frame: .zero) }
  func updateNSView(_ view: Ground, context: Context) { view.dress(shape, look, size, play) }
  func sizeThatFits(_ proposal: ProposedViewSize, nsView: Ground, context: Context) -> CGSize? { CGSize(width: proposal.width ?? 436, height: 204) }
}
