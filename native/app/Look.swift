// How Glide looks: white words on the black of the notch, one colour of your own,
// and the few small controls.

import AppKit

var calm: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

extension Settings {
  static var tint: Tint { get { defaults.string(forKey: "tint").flatMap(Tint.init(hex:)) ?? Tint(hex: "FFD60A")! } set { defaults.set(newValue.hex, forKey: "tint") } }
  static var shape: Shape { get { defaults.string(forKey: "shape").flatMap(Shape.init(rawValue:)) ?? .arrow } set { defaults.set(newValue.rawValue, forKey: "shape") } }
  static var small: Bool { get { defaults.bool(forKey: "small") } set { defaults.set(newValue, forKey: "small") } }
}

// Words on black, from the most to the least important.
enum Ink {
  static let first = NSColor(white: 1, alpha: 0.96), second = NSColor(srgbRed: 0.92, green: 0.92, blue: 0.96, alpha: 0.64), third = NSColor(srgbRed: 0.92, green: 0.92, blue: 0.96, alpha: 0.42)
  static let fill = NSColor(white: 1, alpha: 0.11), over = NSColor(white: 1, alpha: 0.19), box = NSColor(white: 1, alpha: 0.085)
  static let alarm = NSColor(srgbRed: 1, green: 0.42, blue: 0.38, alpha: 1)
}

// A window that never takes the keyboard unless it is told to, and may hang over an edge.
final class BubblePanel: NSPanel {
  var mayType = false
  override var canBecomeKey: Bool { mayType }
  override var canBecomeMain: Bool { false }
  override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }

  static func clear(_ size: NSSize) -> BubblePanel {
    let panel = BubblePanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = testing == nil ? NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1) : .normal
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.animationBehavior = .none
    panel.appearance = NSAppearance(named: .darkAqua)
    return panel
  }
  // Tests keep their windows behind the others and write down which one is which.
  func present(_ name: String) {
    guard !isVisible else { return }
    if testing != nil { ignoresMouseEvents = true; orderBack(nil); FileHandle.standardError.write(Data("\(name) \(windowNumber)\n".utf8)) } else { orderFrontRegardless() }
  }
}

// ── Motion ───────────────────────────────────────────────────────────────

// Calls back once per picture while there is something to move, and not at all
// when everything is still.
final class Ticker: NSObject {
  private var link: Any?, timer: Timer?, last = 0.0
  private let view: NSView, step: (CGFloat) -> Bool // true: go on
  static let slowed = testing == nil ? 1 : Double(ProcessInfo.processInfo.environment["GLIDE_QA_SLOW"] ?? "") ?? 1 // tests look at single pictures
  init(_ view: NSView, _ step: @escaping (CGFloat) -> Bool) { self.view = view; self.step = step }
  var on: Bool { timer != nil || link != nil }
  // Half the pictures are enough when nothing travels.
  var slow = false { didSet {
    guard slow != oldValue, #available(macOS 14.0, *), let link = link as? CADisplayLink else { return }
    link.preferredFrameRateRange = slow ? CAFrameRateRange(minimum: 20, maximum: 40, preferred: 30) : .default
  } }
  func start() {
    guard !on else { return }
    last = CACurrentMediaTime()
    if #available(macOS 14.0, *), testing == nil {
      let made = view.displayLink(target: self, selector: #selector(tick))
      if slow { made.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 40, preferred: 30) }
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
    if !step(CGFloat(time / Ticker.slowed)) { stop() }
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

// ── The sign to the right of the camera ──────────────────────────────────

// One small sign says what is going on: three quiet dots at rest, which grow into a
// sound wave while it listens, run while it works, and end as a tick.
final class Sign: NSView {
  enum Kind { case none, rest, microphone, wave, dots, tick, problem, ask, news }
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
    let names: [Kind: String] = [.microphone: "mic.fill", .tick: "checkmark", .problem: "exclamationmark", .ask: "questionmark", .news: "arrow.down"]
    if let name = names[kind] {
      image.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: kind == .microphone ? 13 : 12, weight: kind == .microphone ? .medium : .bold))
      image.contentTintColor = kind == .microphone ? Ink.second : kind == .problem ? Ink.alarm : kind == .news ? Settings.tint.color : Ink.first
      image.layer?.pop(0.4)
    }
    image.isHidden = names[kind] == nil
    levels = levels.map { _ in 0 }
    CATransaction.begin()
    CATransaction.setAnimationDuration(0.2)
    for (index, bar) in bars.enumerated() {
      bar.removeAnimation(forKey: "beat")
      bar.backgroundColor = Ink.first.cgColor
      bar.opacity = kind == .wave ? 1 : kind == .dots && (1...3).contains(index) ? 0.9 : kind == .rest && (1...3).contains(index) ? 0.36 : 0
    }
    shape()
    CATransaction.commit()
    if kind == .dots && !calm {
      for (index, bar) in bars[1...3].enumerated() {
        let beat = CAKeyframeAnimation(keyPath: "transform")
        beat.values = [CATransform3DIdentity, CATransform3DMakeTranslation(0, 3, 0), CATransform3DIdentity, CATransform3DIdentity].map { NSValue(caTransform3D: $0) }
        beat.keyTimes = [0, 0.2, 0.42, 1]
        beat.duration = 1.15
        beat.beginTime = CACurrentMediaTime() + Double(index) * 0.13
        beat.repeatCount = .infinity
        bar.add(beat, forKey: "beat")
      }
    }
    setAccessibilityRole(press == nil ? .image : .button)
    setAccessibilityLabel([.wave: "Listening. Click to stop.", .microphone: "Talk", .dots: "Working", .tick: "Done", .problem: "Something went wrong", .ask: "A question", .news: "An update is ready"][kind] ?? "")
    toolTip = kind == .wave ? "Stop listening" : kind == .microphone ? "Talk" : nil
  }

  private func shape() {
    for (index, bar) in bars.enumerated() {
      if kind == .dots || kind == .rest {
        let size: CGFloat = kind == .dots ? 3.6 : 3, step: CGFloat = kind == .dots ? 5.8 : 5.4
        bar.cornerRadius = size / 2
        bar.frame = NSRect(x: 11 + CGFloat(index - 2) * step - size / 2, y: 11 - size / 2, width: size, height: size)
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

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { press != nil && (kind == .wave || kind == .microphone) ? super.hitTest(point).map { _ in self } : nil }
  override func mouseUp(with event: NSEvent) { press?() }
  override func mouseDown(with event: NSEvent) {}
  override func accessibilityPerformPress() -> Bool { press?(); return press != nil }
}

// ── Buttons ──────────────────────────────────────────────────────────────

// A round button with a symbol, or a pill with words. `strong` is the white one.
final class Pill: NSView {
  var press: () -> Void = {}
  let text: String
  private let strong: Bool
  init(_ text: String, symbol: String? = nil, strong: Bool = false, small: Bool = false) {
    self.text = text
    self.strong = strong
    let height: CGFloat = symbol != nil ? (small ? 24 : 28) : small ? 24 : 30
    if let symbol {
      super.init(frame: NSRect(x: 0, y: 0, width: height, height: height))
      let image = NSImageView(frame: bounds)
      image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)?.withSymbolConfiguration(.init(pointSize: strong ? 12.5 : small ? 9 : 12.5, weight: strong || small ? .bold : .medium))
      image.contentTintColor = strong ? .black : Ink.first
      addSubview(image)
      toolTip = text
    } else {
      let label = NSTextField(labelWithString: text)
      label.font = .systemFont(ofSize: small ? 12 : 13, weight: .medium)
      label.textColor = strong ? .black : Ink.first
      label.lineBreakMode = .byTruncatingTail
      label.sizeToFit()
      let wide = min(label.frame.width, 280)
      super.init(frame: NSRect(x: 0, y: 0, width: wide + (small ? 20 : 28), height: height))
      label.frame = NSRect(x: small ? 10 : 14, y: (height - label.frame.height) / 2, width: wide, height: label.frame.height)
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
  var enabled = true { didSet { alphaValue = enabled ? 1 : 0.35 } }
  var solid = false { didSet { needsDisplay = true } } // for a place that is not black
  // Says something else for a moment.
  func flash(_ word: String) {
    guard let label = subviews.first as? NSTextField else { return }
    let was = text
    label.stringValue = word
    label.alignment = .center
    label.frame = NSRect(x: 2, y: label.frame.minY, width: frame.width - 4, height: label.frame.height)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { label.stringValue = was }
  }
  override func updateLayer() { layer?.backgroundColor = (strong ? NSColor(white: over ? 1 : 0.94, alpha: 1) : solid ? NSColor(white: over ? 0.24 : 0.1, alpha: 0.94) : over ? Ink.over : Ink.fill).cgColor }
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
  override func mouseUp(with event: NSEvent) { press(down: false); if enabled && bounds.contains(convert(event.locationInWindow, from: nil)) { press() } }
  override func accessibilityPerformPress() -> Bool { press(); return true }
}
