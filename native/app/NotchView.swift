// The notch itself: one black shape around the camera that grows and shrinks on
// springs, and everything Glide says inside it. It is a single window, and the
// shape begins at the top edge of the display in every picture, also the first.

import AppKit

extension Notch {
  static func on(_ screen: NSScreen) -> Notch {
    let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    let plain = testing != nil && ProcessInfo.processInfo.environment["GLIDE_QA_DISPLAY"] == "plain"
    return Notch(display: screen.frame, visible: screen.visibleFrame, inset: plain ? 0 : screen.safeAreaInsets.top,
                 left: plain ? nil : screen.auxiliaryTopLeftArea, right: plain ? nil : screen.auxiliaryTopRightArea,
                 builtIn: !plain && number.map { CGDisplayIsBuiltin($0) != 0 } ?? false)
  }
  // On the display the mouse is on.
  static func current() -> Notch? { Displays.screen(at: NSEvent.mouseLocation).map(on) }
}

// Counted from the upper left, and it takes the first click even while another app is in front.
class Sheet: NSView {
  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class Island: Sheet {
  // What it is to show. Sizes are those of the part below the camera.
  struct Scene: Equatable {
    var words = ""                 // to the left of the camera
    var back = false               // with a way back in front of them
    var sign = Sign.Kind.rest      // to the right of it
    var wide = false               // room for words beside the camera
    var row = CGSize.zero          // the lines below the camera
    var cover = CGSize.zero        // or lines that lie over the top of a page
    var body: CGFloat = 0          // a page
    var rail: CGFloat = 0          // the icons at the bottom
  }

  let panel: BubblePanel
  let sheet = Sheet(), body = Sheet(), rail = Sheet()
  let sign = Sign(), glyph = Glyph()
  private(set) var notch: Notch
  private(set) var scene = Scene()
  private let ground = CALayer(), ears = [CAShapeLayer(), CAShapeLayer()], shade = CALayer(), clip = Sheet(), canvas = Sheet(), title = NSTextField(labelWithString: ""), arrow = NSImageView()
  private var wide = Spring(0), tall = Spring(0), peek = Spring(0, response: 0.3, damping: 0.72), depth = Spring(0, response: 0.35, damping: 1), front = Spring(1, response: 0.34, damping: 0.95)
  private lazy var ticker = Ticker(self) { [weak self] time in self?.step(time) ?? false }
  private static let margin: CGFloat = 56 // for the shadow, only while it is open

  var moved: () -> Void = {}      // the mouse moved over it
  var press: () -> Void = {}      // a click on the part around the camera
  var goBack: () -> Void = {}
  var menuFor: (NSEvent) -> Void = { _ in }

  init(_ notch: Notch) {
    self.notch = notch
    panel = BubblePanel.clear(notch.rest)
    super.init(frame: NSRect(origin: .zero, size: notch.rest))
    wantsLayer = true
    layer?.masksToBounds = false
    shade.shadowOpacity = 0
    shade.shadowRadius = 22
    shade.shadowOffset = CGSize(width: 0, height: 12)
    layer?.addSublayer(shade)
    ground.backgroundColor = .black
    ground.cornerCurve = .continuous
    ground.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] // at the edge only the lower ones are round
    layer?.addSublayer(ground)
    for ear in ears { ear.fillColor = .black; layer?.addSublayer(ear) }
    clip.wantsLayer = true
    clip.layer?.masksToBounds = true
    clip.layer?.cornerCurve = .continuous
    clip.layer?.maskedCorners = ground.maskedCorners
    addSubview(clip)
    canvas.wantsLayer = true
    clip.addSubview(canvas)
    for part in [sheet, body, rail] { part.wantsLayer = true; canvas.addSubview(part) }
    title.font = .systemFont(ofSize: 13, weight: .semibold)
    title.textColor = Ink.first
    title.lineBreakMode = .byTruncatingTail
    title.wantsLayer = true
    title.alphaValue = 0
    arrow.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11.5, weight: .bold))
    arrow.contentTintColor = Ink.second
    arrow.wantsLayer = true
    arrow.alphaValue = 0
    [glyph, arrow, title, sign].forEach(clip.addSubview)
    sign.kind = .rest
    panel.contentView = self
    panel.becomesKeyOnlyIfNeeded = true
    panel.acceptsMouseMovedEvents = true
    panel.title = "Glide"
    wide.jump(notch.rest.width)
    tall.jump(notch.rest.height)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel("Glide")
    lay()
  }
  required init?(coder: NSCoder) { nil }

  // ── What it shows ──

  func show(_ next: Scene, at once: Bool = false) {
    let was = scene
    scene = next
    measure(next)
    let target = size(next)
    let grows = target.height > tall.value + 1 || target.width > wide.value + 1
    // Opening has a little life in it; tucking away has none.
    let feel: (CGFloat, CGFloat) = grows ? (next.body > 0 && was.body > 0 ? (0.36, 0.9) : (0.4, 0.8)) : (0.32, 1)
    say(next, was)
    wide.feel(feel.0, feel.1)
    tall.feel(feel.0, feel.1)
    wide.goal = target.width
    tall.goal = target.height
    depth.goal = next.body > 0 ? 1 : next.row.height > 0 ? 0.55 : 0
    if next != Scene() { peek.goal = 0 }
    // From the first page to another one its line to write in leaves to the side, with the page.
    let slides = was.body > 0 && next.body > 0 && (was.cover == .zero) != (next.cover == .zero)
    front.goal = next.body > 0 && next.cover == .zero ? 0 : 1
    if !slides { front.jump(front.goal) }
    sign.kind = next.sign
    stretch()
    if once || calm || !panel.isVisible { wide.jump(target.width); tall.jump(target.height); depth.jump(depth.goal); peek.jump(0); front.jump(front.goal) }
    lay()
    if !still { ticker.start() } else { settle() }
  }

  private func size(_ scene: Scene) -> CGSize {
    let below = scene.row.height + scene.body + scene.rail
    if below <= 0 { return scene.wide ? notch.strip : notch.rest }
    return notch.size(row: CGSize(width: max(scene.row.width, scene.body > 0 ? Notch.open : 0), height: below))
  }

  private var long: CGFloat = 0, high: CGFloat = 16 // of the words beside the camera
  private func measure(_ next: Scene) {
    guard !next.words.isEmpty, title.stringValue != next.words else { return }
    if title.alphaValue > 0 && !calm { let change = CATransition(); change.type = .fade; change.duration = 0.16; title.layer?.add(change, forKey: "change") }
    title.stringValue = next.words
    let size = title.cell!.cellSize
    (long, high) = (ceil(size.width) + 2, ceil(size.height))
  }
  private func say(_ next: Scene, _ was: Scene) {
    let words = !next.words.isEmpty
    NSAnimationContext.runAnimationGroup {
      $0.duration = calm ? 0 : words ? 0.2 : 0.1
      title.animator().alphaValue = words ? 1 : 0
      arrow.animator().alphaValue = next.back ? 1 : 0
      glyph.animator().alphaValue = next.back ? 0 : glyph.away ? 0.28 : 1
    }
    setAccessibilityValue(next.words)
  }

  // The mouse came near: it leans towards you by a few points.
  func lean(_ on: Bool) {
    guard scene == Scene() || !on, !calm else { return }
    peek.goal = on ? 1 : 0
    stretch()
    ticker.start()
  }

  func move(to notch: Notch) {
    guard notch != self.notch else { return }
    self.notch = notch
    let target = size(scene)
    wide.jump(target.width)
    // On another display it comes out of the edge there.
    if calm || !panel.isVisible { tall.jump(target.height) } else { tall.value = 0; tall.speed = 0; tall.goal = target.height; tall.feel(0.4, 0.86) }
    stretch()
    lay()
    ticker.start()
  }

  // What is there now fades away while the next thing comes, instead of being gone at once.
  func fade() {
    guard !calm, panel.isVisible, tall.value > notch.header + 8, let from = canvas.layer, canvas.bounds.width > 1, canvas.bounds.height > 1 else { return }
    let size = canvas.bounds.size, scale = panel.backingScaleFactor
    guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
    context.scaleBy(x: scale, y: scale)
    context.translateBy(x: 0, y: size.height)
    context.scaleBy(x: 1, y: -1)
    from.render(in: context)
    let ghost = CALayer()
    ghost.contents = context.makeImage()
    ghost.contentsScale = scale
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    ghost.anchorPoint = CGPoint(x: 0.5, y: 0)
    ghost.bounds = CGRect(origin: .zero, size: size)
    ghost.position = CGPoint(x: clip.bounds.midX, y: canvas.frame.minY)
    ghost.opacity = 0
    clip.layer?.addSublayer(ghost)
    CATransaction.commit()
    ghosts.append(ghost)
    let gone = CABasicAnimation(keyPath: "opacity")
    gone.fromValue = 1
    gone.toValue = 0
    gone.duration = 0.15 * Ticker.slowed
    gone.timingFunction = CAMediaTimingFunction(name: .easeOut)
    CATransaction.begin()
    CATransaction.setCompletionBlock { [weak self] in ghost.removeFromSuperlayer(); self?.ghosts.removeAll { $0 === ghost } }
    ghost.add(gone, forKey: "gone")
    CATransaction.commit()
  }
  private var ghosts: [CALayer] = []

  func present() {
    settle()
    lay()
    displayIfNeeded()
    panel.present("notch")
  }

  // ── Every picture ──

  private var still: Bool { [wide, tall, peek, depth, front].allSatisfy(\.still) }
  private func step(_ time: CGFloat) -> Bool {
    for spring in [\Island.wide, \.tall, \.peek, \.depth, \.front] { self[keyPath: spring].step(time) }
    lay()
    if still { settle(); return false }
    return true
  }

  // The window is as large as the shape will get, before it gets there, and shrinks to it afterwards:
  // that way it never moves while it is seen moving.
  private func stretch() {
    let target = size(scene)
    fit(CGSize(width: max(target.width, wide.value) + 16, height: max(target.height, tall.value) + 8), shadow: depth.goal > 0 || depth.value > 0)
  }
  private func settle() {
    DispatchQueue.main.async { [weak self] in self?.moved() } // it may have grown under a mouse that rests
    fit(CGSize(width: wide.value + 10 * peek.value, height: tall.value + 3 * peek.value), shadow: depth.value > 0)
  }

  private func fit(_ size: CGSize, shadow: Bool) {
    let side = shadow ? Island.margin : notch.shoulder(notch.header), under: CGFloat = shadow ? Island.margin : 0
    let width = size.width + 2 * side, height = size.height + under
    var frame = CGRect(x: (notch.center - width / 2).rounded(.down), y: notch.display.maxY - ceil(height), width: ceil(width / 2) * 2, height: ceil(height))
    if testing != nil { frame.origin.x = 2 - frame.width }
    guard panel.frame != frame else { return }
    panel.setFrame(frame, display: false)
    lay()
  }

  private var box = CGRect.zero // the shape without its shoulders, in this view
  private func lay() {
    // Whole pixels only: a layer that ends between two of them shows rubbish at its edge while it moves.
    let pixel = panel.backingScaleFactor, w = ((wide.value + 10 * peek.value) / 2 * pixel).rounded() / pixel * 2, h = (max(0, tall.value + 3 * peek.value) * pixel).rounded() / pixel
    // The camera is not always in the middle of the window by the pixel.
    let middle = testing != nil ? bounds.midX : notch.center - panel.frame.minX
    box = CGRect(x: ((middle - w / 2) * pixel).rounded() / pixel, y: 0, width: w, height: h)
    let corner = notch.corner(h), shoulder = min(notch.shoulder(h), h)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    ground.frame = box
    ground.cornerRadius = corner
    for (index, ear) in ears.enumerated() {
      let x = index == 0 ? box.minX : box.maxX, way: CGFloat = index == 0 ? -1 : 1, path = CGMutablePath()
      path.move(to: CGPoint(x: x - way, y: 0))
      path.addLine(to: CGPoint(x: x + way * shoulder, y: 0))
      path.addCurve(to: CGPoint(x: x, y: shoulder), control1: CGPoint(x: x + way * shoulder * 0.42, y: 0), control2: CGPoint(x: x, y: shoulder * 0.42))
      path.addLine(to: CGPoint(x: x - way, y: shoulder))
      path.closeSubpath()
      ear.path = path
    }
    shade.shadowOpacity = Float(0.42 * depth.value)
    if depth.value > 0 { shade.shadowPath = CGPath(roundedRect: box.insetBy(dx: 4, dy: 0), cornerWidth: min(corner, w / 2 - 4, h / 2), cornerHeight: min(corner, h / 2), transform: nil) }
    CATransaction.commit()
    clip.frame = box
    if !ghosts.isEmpty {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      for ghost in ghosts { let part = min(1, w / ghost.bounds.width); ghost.position.x = w / 2; ghost.transform = CATransform3DMakeScale(part, part, 1) }
      CATransaction.commit()
    }
    clip.layer?.cornerRadius = corner
    // The two sides of the camera move with the edges.
    // and stand above the lines below as soon as there are some.
    let line = notch.header, side = Notch.pocket / 2 + 1 + 8 * min(1, max(0, (h - line) / 36))
    glyph.setFrameOrigin(NSPoint(x: side - glyph.frame.width / 2, y: (line - glyph.frame.height) / 2))
    arrow.frame = NSRect(x: side - 8, y: (line - 18) / 2, width: 12, height: 18)
    // The words are there as soon as there is room for all of them, never as "Lis…".
    let start = side + (scene.back ? 8 : 12)
    let most = (wide.goal - notch.gap) / 2 - start - 4, room = (w - notch.gap) / 2 - start - 4, fits = max(1, min(long, most))
    title.frame = NSRect(x: start, y: ((line - high) / 2).rounded(), width: fits, height: high)
    title.layer?.opacity = Float(min(1, max(0, (room / fits - 0.75) * 4)))
    sign.setFrameOrigin(NSPoint(x: w - side - sign.frame.width / 2, y: (line - sign.frame.height) / 2))
    // What stands below the camera has its final width from the beginning; the shape uncovers it.
    let full = size(scene).width, below = scene.row.height
    canvas.frame = NSRect(x: ((w - full) / 2).rounded(), y: line, width: full, height: max(0, (h - line) * max(1, full / max(1, w))))
    let lines = scene.cover == .zero ? scene.row : scene.cover
    let row = NSRect(x: ((full - lines.width) / 2).rounded() - 46 * (1 - front.value), y: 0, width: lines.width, height: lines.height)
    if lines != .zero { if sheet.frame != row { sheet.frame = row } } else if front.value > 0 { sheet.frame.origin.x = -46 * (1 - front.value) }
    let page = NSRect(x: 0, y: below, width: full, height: scene.body)
    if scene.body > 0 && body.frame != page { body.frame = page }
    // It grows with the shape, so nothing is cut off at the sides on the way.
    let part = min(1, w / full)
    if scene.rail > 0 { rail.frame = NSRect(x: 0, y: max(0, (h - line) / part - scene.rail), width: full, height: scene.rail) }
    var way = CATransform3DMakeTranslation(full / 2, 0, 0)
    way = CATransform3DTranslate(CATransform3DScale(way, part, part, 1), -full / 2, 0, 0)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    canvas.layer?.sublayerTransform = part > 0.999 ? CATransform3DIdentity : way
    CATransaction.commit()
    let open = min(1, max(0, (h - line - 4) / max(1, min(40, tall.goal - line - 4))), max(0, (part - 0.6) / 0.3))
    canvas.alphaValue = open // all of it together, so that nothing shines through the icons
    sheet.alphaValue = below > 0 ? 1 : scene.body > 0 ? front.value : 0
    rail.isHidden = scene.rail <= 0
    body.isHidden = scene.body <= 0
  }

  // ── The mouse ──

  // The shape on the screen, a little generous where it meets the edge.
  var area: CGRect { let at = notch.frame(CGSize(width: wide.value, height: tall.value)); return CGRect(x: at.minX - 2, y: at.minY - 1, width: at.width + 4, height: at.height + 6) }
  func contains(_ mouse: CGPoint) -> Bool { area.contains(mouse) }
  // Clicks beside the shape belong to whatever is there.
  func yield(_ mouse: CGPoint, blocked: Bool = false) {
    guard testing == nil else { return }
    let ignore = blocked || !contains(mouse)
    if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
  }

  override func updateTrackingAreas() {
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
  }
  override func mouseMoved(with event: NSEvent) { moved() }
  override func mouseEntered(with event: NSEvent) { moved() }
  override func mouseExited(with event: NSEvent) { moved() }
  override func hitTest(_ point: NSPoint) -> NSView? { box.contains(convert(point, from: superview)) ? super.hitTest(point) ?? self : nil }
  override func mouseDown(with event: NSEvent) {
    let at = convert(event.locationInWindow, from: nil)
    if event.modifierFlags.contains(.control) { menuFor(event); return }
    guard at.y - box.minY <= notch.header else { return }
    scene.back && at.x < box.minX + 130 ? goBack() : press()
  }

  override func rightMouseDown(with event: NSEvent) { menuFor(event) }
  override func accessibilityPerformPress() -> Bool { press(); return true }

  func close() { ticker.stop(); panel.orderOut(nil) }
}

// The tiny pointer to the left of the camera, in the shape and colour you chose.
final class Glyph: NSView {
  private var figure: Figure?
  var away = false { didSet { if away != oldValue { NSAnimationContext.runAnimationGroup { $0.duration = 0.2; animator().alphaValue = away ? 0.28 : 1 } } } }
  init() {
    super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
    wantsLayer = true
    dress()
  }
  required init?(coder: NSCoder) { nil }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  func dress() {
    figure?.root.removeFromSuperlayer()
    let made = Settings.shape.make(), scale: CGFloat = Settings.shape == .cat ? 1 : Settings.shape.plain ? 0.56 : 0.47
    made.tint = Settings.tint
    made.quiet()
    made.set(Pose())
    layer?.addSublayer(made.root)
    let middle = made.middle
    made.root.transform = CATransform3DMakeScale(scale, scale, 1)
    made.root.position = CGPoint(x: 11 + (22 - middle.x) * scale, y: 11 - (22 - middle.y) * scale)
    figure = made
  }
}
