// Voice mode: a small bar that shows what Glide hears and how far it is. The notch stays what
// it always is. Drag the bar anywhere; the switch at its end turns voice mode off.

import AppKit

final class VoiceBar: Sheet {
  enum Button { case none, stop, undo }
  struct Scene: Equatable {
    var words = ""
    var heard = false  // they are only what the microphone picked up
    var sign = Sign.Kind.wave
    var button = Button.none
  }

  let sign = Sign(), stop = Pill("Stop", symbol: "stop.fill", small: true), undo = Pill("Undo", small: true), lever = Lever()
  var menuFor: (NSEvent) -> Void = { _ in }
  private(set) var shown = false
  private(set) var scene = Scene()
  private let panel = BubblePanel.clear(NSSize(width: 100, height: 100)), ground = Sheet(), title = NSTextField(wrappingLabelWithString: "")
  private var free = CGRect.zero // the display without menu bar and Dock, and a margin
  private static let low: CGFloat = 40, words: CGFloat = 250, margin: CGFloat = 24
  private static let largest = CGSize(width: 14 + 22 + 10 + words + 10 + 56 + 8 + Lever.size.width + 12, height: 78)

  init() {
    super.init(frame: .zero)
    panel.title = "Voice mode"
    panel.contentView = self
    panel.becomesKeyOnlyIfNeeded = true
    panel.alphaValue = 0
    wantsLayer = true
    ground.wantsLayer = true
    ground.layer?.backgroundColor = .black
    ground.layer?.cornerCurve = .continuous
    ground.layer?.cornerRadius = 14
    ground.layer?.borderWidth = 1
    ground.layer?.borderColor = CGColor(gray: 1, alpha: 0.14)
    ground.shadow = NSShadow()
    ground.layer?.shadowOpacity = 0.4
    ground.layer?.shadowRadius = 10
    ground.layer?.shadowOffset = CGSize(width: 0, height: -3)
    addSubview(ground)
    title.font = .systemFont(ofSize: 13, weight: .medium)
    title.isSelectable = false
    title.cell?.truncatesLastVisibleLine = true
    for view in [sign, title, stop, undo, lever] as [NSView] { view.wantsLayer = true; ground.addSubview(view) }
    ground.setAccessibilityElement(true)
    ground.setAccessibilityRole(.group)
    ground.setAccessibilityLabel("Voice mode")
  }
  required init?(coder: NSCoder) { nil }

  // ── Where it is ──

  func move(to screen: NSScreen) { move(to: screen.visibleFrame) }
  private func move(to visible: CGRect) {
    let next = visible.insetBy(dx: 14, dy: 14)
    guard next != free else { return }
    free = next
    place()
  }
  // It grows away from the edge it is nearer to, so it never leaves the display.
  private func area(_ size: CGSize) -> CGRect {
    CGRect(x: free.minX + Settings.spot.x * (free.width - size.width), y: free.minY + Settings.spot.y * (free.height - size.height), width: size.width, height: size.height)
  }
  var frameOnScreen: CGRect { shown ? area(ground.frame.size) : .zero }
  func contains(_ mouse: CGPoint) -> Bool { frameOnScreen.contains(mouse) }
  func yield(_ mouse: CGPoint, blocked: Bool) {
    let ignore = blocked || !contains(mouse)
    if testing == nil, panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
  }

  private func place(moving: Bool = false) {
    guard !free.isEmpty else { return }
    let size = fit(), most = VoiceBar.largest, all = area(most)
    var frame = all.insetBy(dx: -VoiceBar.margin, dy: -VoiceBar.margin).integral
    let inside = area(size)
    let at = NSRect(x: (inside.minX - frame.minX).rounded(), y: (frame.maxY - inside.maxY).rounded(), width: size.width, height: size.height)
    if testing != nil { frame.origin.x = 2 - frame.width }
    if panel.frame != frame { panel.setFrame(frame, display: false) }
    let end = size.width - 12 - Lever.size.width, middle = size.height / 2
    let button: NSView? = scene.button == .none ? nil : scene.button == .stop ? stop : undo
    stop.isHidden = button !== stop
    undo.isHidden = button !== undo
    NSAnimationContext.runAnimationGroup {
      $0.duration = calm || moving || !shown ? 0 : 0.2
      $0.allowsImplicitAnimation = true
      ground.animator().frame = at
      lever.animator().setFrameOrigin(NSPoint(x: end, y: middle - Lever.size.height / 2))
      button?.animator().setFrameOrigin(NSPoint(x: end - 8 - (button?.frame.width ?? 0), y: middle - (button?.frame.height ?? 0) / 2))
    }
    sign.setFrameOrigin(NSPoint(x: 14, y: middle - 11))
    title.frame = NSRect(x: 46, y: ((size.height - lines) / 2).rounded(), width: wide, height: lines)
    ground.layer?.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: 14, cornerHeight: 14, transform: nil)
  }

  private var wide: CGFloat = 0, lines: CGFloat = 16
  private func fit() -> CGSize {
    let one = ceil(title.cell!.cellSize.width) + 2
    // What is being said gets the whole width at once: a bar that jumps with each word is no help.
    wide = scene.heard ? VoiceBar.words : min(VoiceBar.words, max(72, one))
    let tall = title.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: wide, height: 1000)).height
    lines = scene.heard ? 16 : min(3 * 16, ceil(tall))
    let button: CGFloat = scene.button == .none ? 0 : scene.button == .stop ? stop.frame.width + 8 : undo.frame.width + 8
    return CGSize(width: 46 + wide + 10 + button + Lever.size.width + 12, height: max(VoiceBar.low, lines + 22))
  }

  // ── What it says ──

  func show(_ next: Scene) {
    guard next != scene || !shown else { return }
    let was = scene
    scene = next
    title.stringValue = next.words
    title.textColor = next.heard ? Ink.second : Ink.first
    // Of a long sentence the end is what somebody looks for.
    title.maximumNumberOfLines = next.heard ? 1 : 3
    title.lineBreakMode = next.heard ? .byTruncatingHead : .byWordWrapping
    if !next.heard && next.words != was.words && shown && !calm { let change = CATransition(); change.type = .fade; change.duration = 0.16; title.layer?.add(change, forKey: "change") }
    sign.kind = next.sign
    place()
    guard !shown else { return }
    shown = true
    panel.present("voice")
    NSAnimationContext.runAnimationGroup { $0.duration = calm ? 0 : 0.2; panel.animator().alphaValue = 1 }
  }
  func hide() {
    guard shown else { return }
    shown = false
    NSAnimationContext.runAnimationGroup({ $0.duration = calm ? 0 : 0.15; panel.animator().alphaValue = 0 }, completionHandler: { [weak self] in if let self, !self.shown { self.panel.orderOut(nil) } })
  }
  func close() { shown = false; panel.orderOut(nil) }

  // ── The mouse ──

  override func hitTest(_ point: NSPoint) -> NSView? { ground.frame.contains(convert(point, from: superview)) ? super.hitTest(point) ?? self : nil }
  override func rightMouseDown(with event: NSEvent) { menuFor(event) }
  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.control) { menuFor(event); return }
    let from = NSEvent.mouseLocation, begin = area(ground.frame.size)
    while let next = panel.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), next.type != .leftMouseUp {
      let now = NSEvent.mouseLocation
      if let screen = Displays.screen(at: now) { free = screen.visibleFrame.insetBy(dx: 14, dy: 14) }
      let far = CGSize(width: max(1, free.width - begin.width), height: max(1, free.height - begin.height))
      Settings.spot = CGPoint(x: min(1, max(0, (begin.minX + now.x - from.x - free.minX) / far.width)), y: min(1, max(0, (begin.minY + now.y - from.y - free.minY) / far.height)))
      place(moving: true)
    }
  }
}

// The switch of voice mode: a click and it is off.
final class Lever: NSView {
  static let size = NSSize(width: 34, height: 20)
  var press: () -> Void = {}
  private let track = CALayer(), knob = CALayer()
  init() {
    super.init(frame: NSRect(origin: .zero, size: Lever.size))
    wantsLayer = true
    track.frame = bounds
    track.cornerRadius = bounds.height / 2
    knob.frame = NSRect(x: 0, y: 2, width: 16, height: 16)
    knob.cornerRadius = 8
    layer?.addSublayer(track)
    layer?.addSublayer(knob)
    set(true)
    toolTip = "Turn voice mode off"
    setAccessibilityElement(true)
    setAccessibilityRole(.checkBox)
    setAccessibilityLabel("Voice mode")
    setAccessibilityValue(1)
  }
  required init?(coder: NSCoder) { nil }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  // Easy to hit: a little larger than it looks.
  override func hitTest(_ point: NSPoint) -> NSView? { frame.insetBy(dx: -7, dy: -9).contains(point) ? self : nil }
  override func mouseDown(with event: NSEvent) {
    guard !calm else { press(); return }
    CATransaction.begin()
    CATransaction.setAnimationDuration(0.16)
    CATransaction.setCompletionBlock { [weak self] in self?.press(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.set(true) } }
    set(false)
    CATransaction.commit()
  }
  private func set(_ on: Bool) { knob.frame.origin.x = on ? bounds.width - 18 : 2; knob.backgroundColor = on ? .black : .white; track.backgroundColor = on ? Ink.first.cgColor : Ink.over.cgColor }
  override func accessibilityPerformPress() -> Bool { press(); return true }
}
