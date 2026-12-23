// How Glide looks: the yellow pointer, glass, and the few small controls on it.

import AppKit

var calm: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

// ── Motion ───────────────────────────────────────────────────────────────

// A value that follows its goal like something on a spring.
struct Spring {
  var value: CGFloat, goal: CGFloat, speed: CGFloat = 0
  var stiff: CGFloat, damp: CGFloat
  init(_ value: CGFloat, stiff: CGFloat = 320, damp: CGFloat = 30) { self.value = value; goal = value; self.stiff = stiff; self.damp = damp }
  mutating func step(_ time: CGFloat) {
    var left = min(time, 0.05)
    while left > 0 { // small steps keep it steady
      let part = min(left, 1 / 240)
      speed += ((goal - value) * stiff - speed * damp) * part
      value += speed * part
      left -= part
    }
    if still { value = goal; speed = 0 }
  }
  mutating func jump(_ to: CGFloat) { value = to; goal = to; speed = 0 }
  var still: Bool { abs(goal - value) < 0.05 && abs(speed) < 0.5 }
}

// Calls back once per picture while there is something to move, and not at all
// when everything is still.
final class Ticker: NSObject {
  private var link: Any?, timer: Timer?, last = 0.0
  private let view: NSView, step: (CGFloat) -> Bool // true: go on
  init(_ view: NSView, _ step: @escaping (CGFloat) -> Bool) { self.view = view; self.step = step }
  var on: Bool { timer != nil || link != nil }
  func start() {
    guard !on else { return }
    last = CACurrentMediaTime()
    if #available(macOS 14.0, *), testing == nil {
      let made = view.displayLink(target: self, selector: #selector(tick))
      made.add(to: .main, forMode: .common)
      link = made
    } else {
      let made = Timer(timeInterval: 1 / 60, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
      RunLoop.main.add(made, forMode: .common)
      timer = made
    }
  }
  func stop() {
    if #available(macOS 14.0, *) { (link as? CADisplayLink)?.invalidate() }
    timer?.invalidate()
    link = nil
    timer = nil
  }
  @objc private func tick() {
    let now = CACurrentMediaTime(), time = now - last
    last = now
    if !step(CGFloat(time)) { stop() }
  }
}

extension CALayer {
  func pop(_ from: CGFloat = 0.8) {
    guard !calm else { return }
    let spring = CASpringAnimation(keyPath: "transform.scale")
    spring.fromValue = from
    spring.toValue = 1
    spring.stiffness = 380
    spring.damping = 22
    spring.duration = spring.settlingDuration
    add(spring, forKey: "pop")
  }
}

// ── The pointer ──────────────────────────────────────────────────────────

// The same pointer the helper draws (native/livedesk.m): from outside in a white
// line, a black rim and the yellow face, so one of them stands out anywhere.
final class Dart: NSView {
  static let size = NSSize(width: 60, height: 60), tip = CGPoint(x: 20, y: 40) // the tip, from the lower left
  private let body = CALayer(), halo = CAShapeLayer(), badge = CAShapeLayer()
  var press: (NSEvent) -> Void = { _ in }, menuFor: (NSEvent) -> Void = { _ in }

  static func path(_ scale: CGFloat, tip: CGPoint, up: Bool) -> CGPath {
    let path = CGMutablePath()
    for (index, point) in [(0.0, 0.0), (4.7, 16.4), (8.4, 10.6), (15.4, 9.6)].enumerated() {
      let at = CGPoint(x: tip.x + point.0 * scale, y: tip.y + (up ? 1 : -1) * point.1 * scale)
      if index == 0 { path.move(to: at) } else { path.addLine(to: at) }
    }
    path.closeSubpath()
    return path
  }

  init() {
    super.init(frame: NSRect(origin: .zero, size: Dart.size))
    wantsLayer = true
    let path = Dart.path(1.35, tip: Dart.tip, up: false), line = CAShapeLayer(), rim = CAShapeLayer(), shape = CAShapeLayer(), face = CAGradientLayer()
    for layer in [line, rim, shape] { layer.frame = bounds; layer.path = path; layer.lineJoin = .round }
    line.fillColor = .white
    line.strokeColor = .white
    line.lineWidth = 6
    rim.fillColor = CGColor(gray: 0.045, alpha: 1)
    rim.strokeColor = rim.fillColor
    rim.lineWidth = 3.6
    face.frame = bounds
    face.colors = [NSColor(srgbRed: 1, green: 0.907, blue: 0.443, alpha: 1).cgColor, yellow.cgColor]
    face.startPoint = CGPoint(x: 0.33, y: 0.67)
    face.endPoint = CGPoint(x: 0.6, y: 0.3)
    face.mask = shape
    body.frame = bounds
    body.anchorPoint = CGPoint(x: Dart.tip.x / bounds.width, y: Dart.tip.y / bounds.height)
    body.position = Dart.tip
    body.shadowOpacity = 0.35
    body.shadowRadius = 3
    body.shadowOffset = CGSize(width: 0, height: -1.5)
    // A soft light around the tip.
    halo.path = CGPath(ellipseIn: CGRect(x: -7, y: -7, width: 14, height: 14), transform: nil)
    halo.fillColor = yellow.withAlphaComponent(0.55).cgColor
    halo.shadowColor = yellow.cgColor
    halo.shadowOpacity = 1
    halo.shadowRadius = 7
    halo.shadowOffset = .zero
    halo.position = CGPoint(x: Dart.tip.x + 1, y: Dart.tip.y - 1)
    halo.opacity = 0
    layer?.addSublayer(halo)
    layer?.addSublayer(body)
    [line, rim, face].forEach { body.addSublayer($0) }
    // A new Glide is there: a small arrow down, next to the pointer's foot.
    badge.path = CGPath(ellipseIn: CGRect(x: -8, y: -8, width: 16, height: 16), transform: nil)
    badge.fillColor = CGColor(gray: 0.045, alpha: 1)
    badge.strokeColor = .white
    badge.lineWidth = 1.6
    badge.position = CGPoint(x: 47, y: 13)
    badge.opacity = 0
    let down = CAShapeLayer(), stroke = CGMutablePath()
    stroke.addLines(between: [CGPoint(x: 0, y: 4), CGPoint(x: 0, y: -3.6)])
    stroke.addLines(between: [CGPoint(x: -3.2, y: -0.6), CGPoint(x: 0, y: -3.8), CGPoint(x: 3.2, y: -0.6)])
    down.path = stroke
    down.fillColor = nil
    down.strokeColor = yellow.cgColor
    down.lineWidth = 2
    down.lineCap = .round
    down.lineJoin = .round
    badge.addSublayer(down)
    layer?.addSublayer(badge)
    setAccessibilityLabel("Glide")
    setAccessibilityHelp("Click to tell Glide what to do. Right-click for the menu.")
    setAccessibilityRole(.button)
    setAccessibilityElement(true)
  }
  required init?(coder: NSCoder) { nil }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  // The arrow is a button for the update while there is one.
  var update = "" { didSet {
    guard update != oldValue else { return }
    badge.opacity = update.isEmpty ? 0 : 1
    if !update.isEmpty { badge.pop(0.3) }
    toolTip = update.isEmpty ? "Click to tell Glide what to do. Drag to move it, right-click for the menu." : "Click to update to Glide \(update). Right-click for the menu."
    setAccessibilityHelp(toolTip)
  } }

  // Where it takes clicks, from the lower left of its window.
  var reach: NSRect { update.isEmpty ? NSRect(x: 15, y: 13, width: 32, height: 33) : NSRect(x: 15, y: 4, width: 41, height: 42) }
  // Only the arrow itself, not the clear square around it.
  override func hitTest(_ point: NSPoint) -> NSView? { reach.contains(convert(point, from: superview)) ? self : nil }
  override func mouseDown(with event: NSEvent) { event.modifierFlags.contains(.control) ? menuFor(event) : press(event) }
  override func rightMouseDown(with event: NSEvent) { menuFor(event) }
  override func accessibilityPerformPress() -> Bool { if let event = NSApp.currentEvent { press(event) }; return true }

  // It clicks: a short squeeze and a ring that runs outwards.
  func click() {
    guard !calm else { return }
    let squeeze = CAKeyframeAnimation(keyPath: "transform.scale")
    squeeze.values = [1, 0.78, 1.04, 1]
    squeeze.keyTimes = [0, 0.35, 0.75, 1]
    squeeze.duration = 0.24
    body.add(squeeze, forKey: "press")
    let ring = CAShapeLayer()
    ring.path = CGPath(ellipseIn: CGRect(x: -9, y: -9, width: 18, height: 18), transform: nil)
    ring.position = halo.position
    ring.fillColor = nil
    ring.strokeColor = yellow.cgColor
    ring.lineWidth = 2
    ring.opacity = 0
    layer?.insertSublayer(ring, at: 0)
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

  // While it listens, light around the tip follows the voice.
  func hear(_ level: Float) {
    CATransaction.begin()
    CATransaction.setAnimationDuration(0.09)
    halo.opacity = 0.35 + 0.65 * level
    let wide = 0.8 + 1.1 * CGFloat(level)
    halo.transform = CATransform3DMakeScale(wide, wide, 1)
    CATransaction.commit()
  }

  enum Mood { case still, listening, thinking }
  var mood = Mood.still { didSet {
    guard mood != oldValue else { return }
    body.removeAnimation(forKey: "mood")
    if mood != .listening { halo.opacity = 0 } else { hear(0) }
    guard mood == .thinking, !calm else { return }
    // It sways a little while it thinks about the next step.
    let sway = CAKeyframeAnimation(keyPath: "transform.rotation.z")
    sway.values = [0, 0.13, 0, -0.1, 0]
    sway.calculationMode = .cubic
    sway.duration = 2.2
    sway.repeatCount = .infinity
    body.add(sway, forKey: "mood")
  } }

  // It leans into the way it flies.
  func lean(_ speed: CGFloat) {
    guard mood != .thinking || abs(speed) > 60 else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    body.transform = CATransform3DMakeRotation(calm ? 0 : -max(-0.28, min(0.28, speed / 5200)), 0, 0, 1)
    CATransaction.commit()
  }
}

// ── Glass ────────────────────────────────────────────────────────────────

// Liquid Glass where macOS has it (26 and later), the frosted panel before.
func glass(around content: NSView, radius: CGFloat) -> NSView {
  if let Glass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
    let view = Glass.init(frame: content.frame)
    view.setValue(radius, forKey: "cornerRadius")
    view.setValue(content, forKey: "contentView")
    view.setValue(NSColor.windowBackgroundColor.withAlphaComponent(0.55), forKey: "tintColor") // words stay readable on any desktop
    return view
  }
  let view = NSVisualEffectView(frame: content.frame)
  view.material = .popover
  view.state = .active
  view.wantsLayer = true
  view.layer?.cornerRadius = radius
  view.layer?.cornerCurve = .continuous
  view.layer?.masksToBounds = true
  view.addSubview(content)
  return view
}

// ── The sign in front of the words ───────────────────────────────────────

// One small sign says what is going on: a sound wave while it listens, three
// dots while it works, a tick when it is done.
final class Sign: NSView {
  enum Kind { case none, microphone, wave, dots, tick, problem }
  private let bars = (0..<5).map { _ in CALayer() }, image = NSImageView()
  private var levels = [CGFloat](repeating: 0, count: 3)
  var press: (() -> Void)?

  init() {
    super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
    wantsLayer = true
    for bar in bars { layer?.addSublayer(bar) }
    image.frame = bounds
    image.wantsLayer = true
    addSubview(image)
    setAccessibilityElement(true)
    paint()
  }
  required init?(coder: NSCoder) { nil }

  var kind = Kind.none { didSet { if kind != oldValue { paint() } } }

  private func paint() {
    let names: [Kind: String] = [.microphone: "mic.fill", .tick: "checkmark", .problem: "exclamationmark"]
    if let name = names[kind] {
      image.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: kind == .microphone ? 13 : 12, weight: kind == .microphone ? .medium : .bold))
      image.contentTintColor = kind == .microphone ? .secondaryLabelColor : .labelColor
      image.layer?.pop(0.4)
    }
    image.isHidden = names[kind] == nil
    levels = levels.map { _ in 0 }
    CATransaction.begin()
    CATransaction.setAnimationDuration(0.2)
    effectiveAppearance.performAsCurrentDrawingAppearance {
      for (index, bar) in bars.enumerated() {
        bar.removeAnimation(forKey: "beat")
        bar.backgroundColor = kind == .wave ? NSColor.labelColor.cgColor : NSColor.secondaryLabelColor.cgColor
        bar.opacity = kind == .wave || (kind == .dots && index < 3) ? 1 : 0
      }
    }
    shape()
    CATransaction.commit()
    if kind == .dots && !calm {
      for (index, bar) in bars.prefix(3).enumerated() {
        let beat = CAKeyframeAnimation(keyPath: "transform")
        beat.values = [CATransform3DIdentity, CATransform3DScale(CATransform3DMakeTranslation(0, 2.5, 0), 1.15, 1.15, 1), CATransform3DIdentity, CATransform3DIdentity].map { NSValue(caTransform3D: $0) }
        beat.keyTimes = [0, 0.2, 0.42, 1]
        beat.duration = 1.15
        beat.beginTime = CACurrentMediaTime() + Double(index) * 0.13
        beat.repeatCount = .infinity
        bar.add(beat, forKey: "beat")
      }
    }
    setAccessibilityRole(press == nil ? .image : .button)
    setAccessibilityLabel(kind == .wave ? "Listening. Click to stop." : kind == .microphone ? "Talk" : kind == .dots ? "Working" : kind == .tick ? "Done" : "")
    toolTip = kind == .wave ? "Stop listening" : kind == .microphone ? "Talk" : nil
  }

  private func shape() {
    for (index, bar) in bars.enumerated() {
      if kind == .dots {
        bar.cornerRadius = 2.25
        bar.frame = NSRect(x: 2.5 + CGFloat(index) * 6.4, y: 8.75, width: 4.5, height: 4.5)
      } else {
        // A small wave even in silence; louder, the middle grows most, and every bar a little on its own.
        let away = abs(index - 2), wobble = 0.78 + 0.22 * sin(CGFloat(CACurrentMediaTime()) * 9 + CGFloat(index) * 1.7)
        let tall = [9, 6.5, 4.5][away] + 13 * min(1, levels[0]) * [1, 0.72, 0.45][away] * wobble
        bar.cornerRadius = 1.25
        bar.frame = NSRect(x: 2 + CGFloat(index) * 4, y: 11 - tall / 2, width: 2.5, height: tall)
      }
    }
  }

  // How loud it is now, 0 to 1, about twenty times a second.
  func hear(_ level: Float) {
    guard kind == .wave else { return }
    levels = [CGFloat(level)] + levels.dropLast()
    CATransaction.begin()
    CATransaction.setAnimationDuration(0.07)
    shape()
    CATransaction.commit()
  }

  override func viewDidChangeEffectiveAppearance() { paint() }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { press != nil && (kind == .wave || kind == .microphone) ? super.hitTest(point).map { _ in self } : nil }
  override func mouseUp(with event: NSEvent) { press?() }
  override func mouseDown(with event: NSEvent) {}
  override func accessibilityPerformPress() -> Bool { press?(); return press != nil }
}

// ── Buttons ──────────────────────────────────────────────────────────────

// A round button with a symbol, or a pill with words. `strong` is the yellow one.
final class Pill: NSView {
  var press: () -> Void = {}
  let text: String
  private let strong: Bool
  init(_ text: String, symbol: String? = nil, strong: Bool = false, small: Bool = false) {
    self.text = text
    self.strong = strong
    let height: CGFloat = symbol != nil ? 22 : small ? 22 : 28
    if let symbol {
      super.init(frame: NSRect(x: 0, y: 0, width: height, height: height))
      let image = NSImageView(frame: bounds)
      image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)?.withSymbolConfiguration(.init(pointSize: 9.5, weight: .bold))
      image.contentTintColor = strong ? .black : .labelColor
      addSubview(image)
      toolTip = text
    } else {
      let label = NSTextField(labelWithString: text)
      label.font = .systemFont(ofSize: small ? 12 : 13, weight: .medium)
      label.textColor = strong ? NSColor(white: 0.07, alpha: 1) : .labelColor
      label.lineBreakMode = .byTruncatingTail
      label.sizeToFit()
      let wide = min(label.frame.width, 230)
      super.init(frame: NSRect(x: 0, y: 0, width: wide + (small ? 18 : 26), height: height))
      label.frame = NSRect(x: small ? 9 : 13, y: (height - label.frame.height) / 2, width: wide, height: label.frame.height)
      addSubview(label)
    }
    wantsLayer = true
    layer?.cornerRadius = height / 2
    layer?.cornerCurve = .continuous
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(text)
  }
  required init?(coder: NSCoder) { nil }
  private var over = false { didSet { needsDisplay = true } }
  override func updateTrackingAreas() {
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
  }
  override func mouseEntered(with event: NSEvent) { over = true }
  override func mouseExited(with event: NSEvent) { over = false }
  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() { effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = strong ? yellow.withAlphaComponent(over ? 0.85 : 1).cgColor : NSColor.labelColor.withAlphaComponent(over ? 0.2 : 0.11).cgColor } }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
  private func press(down: Bool) {
    guard !calm else { return }
    let spring = CASpringAnimation(keyPath: "transform.scale")
    spring.fromValue = down ? 1 : 0.94
    spring.toValue = down ? 0.94 : 1
    spring.stiffness = 700
    spring.damping = 30
    layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
    layer?.position = CGPoint(x: frame.midX, y: frame.midY)
    layer?.transform = down ? CATransform3DMakeScale(0.94, 0.94, 1) : CATransform3DIdentity
    layer?.add(spring, forKey: "press")
  }
  override func mouseDown(with event: NSEvent) { press(down: true) }
  override func mouseUp(with event: NSEvent) { press(down: false); if bounds.contains(convert(event.locationInWindow, from: nil)) { press() } }
  override func accessibilityPerformPress() -> Bool { press(); return true }
}
