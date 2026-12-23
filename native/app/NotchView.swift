import AppKit

extension Notch {
  static func current() -> Notch? {
    let screens = NSScreen.screens
    func builtIn(_ screen: NSScreen) -> Bool {
      guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
      return CGDisplayIsBuiltin(number.uint32Value) != 0
    }
    let camera = screens.first { $0.safeAreaInsets.top > 0 || $0.auxiliaryTopLeftArea?.isEmpty == false }
    let starting = screens.first { builtIn($0) && (32...46).contains($0.frame.maxY - $0.visibleFrame.maxY) }
    guard let screen = camera ?? starting ?? screens.first else { return nil }
    return Notch(display: screen.frame, visible: screen.visibleFrame, inset: screen.safeAreaInsets.top,
                 left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea, builtIn: builtIn(screen))
  }
}

// One silhouette for the camera, controls and editor. The two reverse curves
// meet the top edge tangentially, even mid-animation.
final class NotchView: NSView {
  var press: (NSEvent) -> Void = { _ in }
  var menuFor: (NSEvent) -> Void = { _ in }
  var activate: () -> Void = {}
  var settings: () -> Void = {}
  private let gear = NSButton()
  private let handle = NotchHandle()
  private var attached = true
  private var header: CGFloat = 32
  override var isFlipped: Bool { true }

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.masksToBounds = true
    handle.press = { [weak self] in self?.press($0) }
    handle.activate = { [weak self] in self?.activate() }
    addSubview(handle)
    gear.isBordered = false
    gear.image = NSImage(systemSymbolName: "gearshape.fill", accessibilityDescription: "Settings")?
      .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
    gear.imagePosition = .imageOnly
    gear.contentTintColor = NSColor(white: 0.86, alpha: 1)
    gear.setAccessibilityLabel("Glide Settings")
    gear.toolTip = "Glide Settings"
    gear.target = self
    gear.action = #selector(openSettings)
    addSubview(gear)
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc private func openSettings() { settings() }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) { press(event) }
  override func rightMouseDown(with event: NSEvent) { menuFor(event) }

  func showPointer(_ on: Bool, targeted: Bool = false, listening: Bool = false) {
    handle.set(on, targeted: targeted, listening: listening)
  }

  func fit(_ notch: Notch, sheet: NSView?, row: CGSize) {
    attached = notch.attached
    header = notch.header
    let side = min(36, header)
    handle.frame = NSRect(x: Notch.inset - side / 2, y: (header - side) / 2, width: side, height: side)
    gear.frame = NSRect(x: bounds.width - Notch.inset - side / 2, y: (header - side) / 2, width: side, height: side)
    if let sheet {
      sheet.isHidden = row == .zero
      if row != .zero {
        // Never let a line of text or its field editor enter the camera strip.
        sheet.frame = NSRect(x: ((bounds.width - row.width) / 2).rounded(), y: header + 2,
                             width: row.width, height: row.height)
        sheet.alphaValue = min(1, max(0, (bounds.height - header - 5) / max(1, row.height * 0.6)))
      }
    }
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    let w = bounds.width, h = bounds.height
    NSColor.black.setFill()
    guard attached else {
      let r = min(h / 2, 22)
      NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
      return
    }
    let t = min(1, max(0, (h - header) / 48))
    let a = 6 + 6 * t, r = 14 + 11 * t, b = w - a
    let p = NSBezierPath()
    p.move(to: .zero)
    p.curve(to: .init(x: a, y: a), controlPoint1: .init(x: a * 0.552, y: 0), controlPoint2: .init(x: a, y: a * 0.448))
    p.line(to: .init(x: a, y: h - r))
    p.curve(to: .init(x: a + r, y: h), controlPoint1: .init(x: a, y: h - r * 0.448), controlPoint2: .init(x: a + r * 0.448, y: h))
    p.line(to: .init(x: b - r, y: h))
    p.curve(to: .init(x: b, y: h - r), controlPoint1: .init(x: b - r * 0.448, y: h), controlPoint2: .init(x: b, y: h - r * 0.448))
    p.line(to: .init(x: b, y: a))
    p.curve(to: .init(x: w, y: 0), controlPoint1: .init(x: b, y: a * 0.448), controlPoint2: .init(x: w - a * 0.552, y: 0))
    p.close()
    p.fill()
  }
}

private final class NotchHandle: NSView {
  var press: (NSEvent) -> Void = { _ in }
  var activate: () -> Void = {}
  private var occupied = false, targeted = false, listening = false
  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) { press(event) }
  override func accessibilityPerformPress() -> Bool { activate(); return true }
  override init(frame: NSRect) {
    super.init(frame: frame)
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
  }
  required init?(coder: NSCoder) { fatalError() }

  func set(_ on: Bool, targeted: Bool, listening: Bool) {
    if occupied == on && self.targeted == targeted && self.listening == listening && toolTip != nil { return }
    occupied = on
    self.targeted = targeted
    self.listening = listening
    toolTip = on ? "Ask Glide · Drag out to undock" : "Dock the Glide pointer"
    setAccessibilityLabel(on ? "Ask Glide" : "Dock Glide")
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    let x = bounds.midX, y = bounds.midY
    if !occupied {
      let ring = NSBezierPath(ovalIn: NSRect(x: x - 7, y: y - 7, width: 14, height: 14))
      (targeted ? yellow : NSColor(white: 0.66, alpha: 1)).setStroke()
      ring.lineWidth = 1.5
      ring.stroke()
      return
    }
    guard let c = NSGraphicsContext.current?.cgContext else { return }
    c.addPath(Dart.path(0.98, tip: CGPoint(x: x - 7, y: y - 8), up: true))
    c.setLineJoin(.round)
    c.setStrokeColor(NSColor.white.cgColor)
    c.setLineWidth(1.1)
    c.setFillColor(yellow.cgColor)
    c.drawPath(using: .fillStroke)
    if listening {
      NSColor.systemGreen.setFill()
      NSBezierPath(ovalIn: NSRect(x: x + 6, y: y - 10, width: 5, height: 5)).fill()
    }
  }
}
