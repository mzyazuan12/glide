// Answers, as captions near the lower middle of the screen you are on: large
// words that appear while they are being written, a few lines at a time. Clicks
// go through them. With the mouse on them they wait, and a few buttons appear.

import AppKit

final class Captions {
  private let panel = BubblePanel.clear(NSSize(width: 100, height: 100))
  private let root = Sheet(), glass = NSVisualEffectView(), lines = Sheet()
  private let bar = Sheet(), copy = Pill("Copy", small: true), keep = Pill("Keep", small: true), shut = Pill("Close", small: true)
  private var layers: [[CATextLayer]] = []
  private var pace = CaptionPace(), text = "", timer: Timer?, last = 0.0
  private var area = CGRect.zero, font = NSFont.systemFont(ofSize: 26, weight: .medium), step: CGFloat = 36, fit: CGFloat = 780
  private var hovered = false, kept = false
  private var page: NSScrollView?
  private(set) var visible = false
  var speaking: () -> Bool = { false } // it stays while its words are being said
  var avoid: () -> CGRect = { .zero }  // the bar of voice mode
  static let side: CGFloat = 26, edge: CGFloat = 17, under: CGFloat = 40

  init() {
    panel.title = "Glide answer"
    panel.ignoresMouseEvents = true
    panel.alphaValue = 0
    panel.contentView = root
    root.wantsLayer = true
    glass.material = .hudWindow
    glass.blendingMode = .behindWindow
    glass.state = .active
    glass.wantsLayer = true
    glass.layer?.cornerCurve = .continuous
    glass.layer?.masksToBounds = true
    root.addSubview(glass)
    let ground = Sheet()
    ground.wantsLayer = true
    ground.autoresizingMask = [.width, .height]
    ground.layer?.backgroundColor = CGColor(gray: 0.03, alpha: 0.62)
    glass.addSubview(ground)
    lines.wantsLayer = true
    lines.layer?.masksToBounds = true
    root.addSubview(lines)
    bar.wantsLayer = true
    bar.alphaValue = 0
    root.addSubview(bar)
    var x: CGFloat = 0
    for button in [copy, keep, shut] { bar.addSubview(button); button.setFrameOrigin(NSPoint(x: x, y: 0)); x += button.frame.width + 6; button.solid = true }
    bar.setFrameSize(NSSize(width: x - 6, height: 24))
    copy.press = { [weak self] in
      guard let self else { return }
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(self.text, forType: .string)
      self.copy.flash("Copied")
    }
    keep.press = { [weak self] in self?.pin() }
    shut.press = { [weak self] in self?.dismiss() }
  }

  // ── Words ──

  // `more`: the same answer, a little longer. False: there is no display to show it on.
  @discardableResult func show(_ raw: String, more: Bool = false, ended: Bool) -> Bool {
    let next = CaptionPace.plain(raw)
    guard !next.isEmpty else { return false }
    if more && !visible && !text.isEmpty { text = next; return true } // it was closed while it was being written
    if kept { text = next; fill(); return true }
    let fresh = !visible || !(more && next.hasPrefix(text.trimmingCharacters(in: .whitespaces)))
    if fresh { guard place() else { return false } }
    text = next
    let measure = { [font] (word: String) in ceil((word as NSString).size(withAttributes: [.font: font, .kern: -0.3]).width * 10) / 10 }
    let set = fresh && ended ? CaptionPace.balanced(next, fit: fit, width: measure) : CaptionPace.lines(next, fit: fit, width: measure)
    if fresh {
      layers.flatMap { $0 }.forEach { $0.removeFromSuperlayer() }
      layers = []
      pace = CaptionPace()
    }
    pace.set(set)
    pace.ended = ended
    if calm { pace.finish() }
    draw()
    if !visible {
      visible = true
      panel.present("caption")
      NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = 1 }
    }
    if ended { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: next, .priority: NSAccessibilityPriorityLevel.medium.rawValue]) }
    run()
    return true
  }

  private func place() -> Bool {
    let mouse = NSEvent.mouseLocation
    guard let screen = Displays.screen(at: mouse)?.visibleFrame ?? (testing == nil ? nil : NSRect(x: 0, y: 0, width: 1440, height: 900)) else { return false }
    let size = min(28, max(21, (screen.width / 62).rounded()))
    font = .systemFont(ofSize: size, weight: .medium)
    step = (size * 1.36).rounded()
    fit = min(screen.width * 0.6, size * 31)
    let width = fit + 2 * Captions.side + 8, height = step * CGFloat(CaptionPace.shown) + 2 * Captions.edge + Captions.under
    area = CGRect(x: (screen.midX - width / 2).rounded(), y: (screen.minY + max(24, screen.height * 0.105) - Captions.under).rounded(), width: width.rounded(), height: height.rounded())
    let other = avoid()
    if area.insetBy(dx: Captions.side, dy: 0).intersects(other) { area.origin.y = min(screen.maxY - height, other.maxY + 12 - Captions.under) }
    var frame = area
    if testing != nil { frame.origin.x = 2 - frame.width }
    panel.setFrame(frame, display: false)
    root.frame = NSRect(origin: .zero, size: frame.size)
    box = .zero
    return true
  }

  private var box = CGRect.zero // the glass, counted from the upper left of the window
  private func draw() {
    let shown = min(CaptionPace.shown, max(1, count))
    let space = (" " as NSString).size(withAttributes: [.font: font, .kern: -0.3]).width
    // As wide as the widest line that can be seen.
    var widest: CGFloat = 0, wide: [CGFloat] = []
    for line in pace.lines { let width = line.reduce(-space) { $0 + space + ($1 as NSString).size(withAttributes: [.font: font, .kern: -0.3]).width }; wide.append(width) }
    var seen = 0
    for (index, line) in pace.lines.enumerated() { if index >= pace.top && seen < pace.words { widest = max(widest, wide[index]) }; seen += line.count }
    let old = box
    box = CGRect(x: 0, y: 0, width: ceil(max(widest, 40)) + 2 * Captions.side, height: CGFloat(shown) * step + 2 * Captions.edge)
    if old.width > box.width && !pace.ended { box.size.width = old.width } // it does not breathe with every line
    box.origin = CGPoint(x: ((root.bounds.width - box.width) / 2).rounded(), y: root.bounds.height - Captions.under - box.height)
    let set = {
      self.glass.frame = self.box
      self.lines.frame = self.box.insetBy(dx: 0, dy: Captions.edge - 5)
    }
    if old == .zero || calm { set() } else if old != box { NSAnimationContext.runAnimationGroup { $0.duration = 0.28; $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1); $0.allowsImplicitAnimation = true; set() } }
    glass.layer?.cornerRadius = min(26, box.height / 2)
    bar.setFrameOrigin(NSPoint(x: ((root.bounds.width - bar.frame.width) / 2).rounded(), y: box.maxY + 9))

    var index = 0
    let scale = panel.backingScaleFactor
    CATransaction.begin()
    CATransaction.setAnimationDuration(calm ? 0 : 0.34)
    CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1))
    for (row, line) in pace.lines.enumerated() {
      if layers.count <= row { layers.append([]) }
      var x = (box.width - wide[row]) / 2
      let y = 5 + CGFloat(row - pace.top) * step + (step - font.pointSize * 1.22) / 2
      for (at, word) in line.enumerated() {
        let size = (word as NSString).size(withAttributes: [.font: font, .kern: -0.3])
        let on = index < pace.words && row >= pace.top - 1, frame = CGRect(x: x, y: y, width: ceil(size.width) + 2, height: ceil(size.height))
        if layers[row].count <= at {
          if on {
            let layer = CATextLayer()
            layer.contentsScale = scale
            layer.string = NSAttributedString(string: word, attributes: [.font: font, .kern: -0.3, .foregroundColor: NSColor.white])
            layers[row].append(layer)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.frame = frame.offsetBy(dx: 0, dy: calm ? 0 : 5)
            layer.opacity = 0
            lines.layer?.addSublayer(layer)
            CATransaction.commit()
            CATransaction.flush() // the word begins below its place and comes up
          } else { index += 1; x += size.width + space; continue }
        }
        let layer = layers[row][at]
        if (layer.string as? NSAttributedString)?.string != word { layer.string = NSAttributedString(string: word, attributes: [.font: font, .kern: -0.3, .foregroundColor: NSColor.white]) }
        layer.frame = frame
        layer.opacity = row < pace.top ? 0 : 1
        index += 1
        x += size.width + space
      }
    }
    CATransaction.commit()
  }
  // Lines with at least one word that can be seen, not counting the ones that left.
  private var count: Int { var seen = 0, out = 0; for (index, line) in pace.lines.enumerated() { if seen < pace.words && index >= pace.top { out += 1 }; seen += line.count }; return out }

  private func run() {
    guard timer == nil else { return }
    last = CACurrentMediaTime()
    let made = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
    made.tolerance = 0.01
    RunLoop.main.add(made, forMode: .common)
    timer = made
  }
  private func tick() {
    let now = CACurrentMediaTime(), time = now - last
    last = now
    guard visible, !kept else { timer?.invalidate(); timer = nil; return }
    if hovered { return }
    let before = (pace.words, pace.top)
    pace.step(time)
    if before != (pace.words, pace.top) { draw() }
    if pace.over && !speaking() { dismiss() }
  }

  // ── The mouse ──

  private var glassArea: CGRect { CGRect(x: area.minX + box.minX, y: area.maxY - box.maxY, width: box.width, height: box.height) }
  func contains(_ mouse: CGPoint) -> Bool { visible && glassArea.contains(mouse) }
  func mouse(at point: CGPoint) {
    guard visible, testing == nil else { return }
    if kept { area = panel.frame } // somebody may have moved it
    let buttons = CGRect(x: area.minX + bar.frame.minX - 8, y: area.maxY - bar.frame.maxY - 8, width: bar.frame.width + 16, height: bar.frame.height + 20)
    let on = glassArea.contains(point) || (hovered && buttons.contains(point))
    if on != hovered { hover(on) }
    panel.ignoresMouseEvents = kept ? !(on || buttons.contains(point)) : !(hovered && buttons.contains(point))
  }
  func hover(_ on: Bool) {
    hovered = on
    if !on { last = CACurrentMediaTime() }
    NSAnimationContext.runAnimationGroup { $0.duration = on ? 0.16 : 0.3; bar.animator().alphaValue = on || kept ? 1 : 0 }
  }

  // ── Keeping it ──

  // All of it, to read in peace, to select from, and to move out of the way.
  func pin() {
    guard visible, !kept else { return }
    kept = true
    keep.isHidden = true
    copy.setFrameOrigin(.zero)
    shut.setFrameOrigin(NSPoint(x: copy.frame.maxX + 6, y: 0))
    bar.setFrameSize(NSSize(width: shut.frame.maxX, height: 24))
    lines.isHidden = true
    let view = NSTextView(), scroll = NSScrollView()
    view.isEditable = false
    view.isSelectable = true
    view.drawsBackground = false
    view.textContainerInset = .zero
    view.textContainer?.lineFragmentPadding = 0
    view.textContainer?.widthTracksTextView = true
    view.isVerticallyResizable = true
    view.autoresizingMask = [.width]
    view.setAccessibilityLabel("Answer")
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.scrollerStyle = .overlay
    scroll.autohidesScrollers = true
    scroll.documentView = view
    root.addSubview(scroll)
    page = scroll
    panel.isMovableByWindowBackground = true
    fill()
    bar.alphaValue = 1
  }

  private func fill() {
    guard let page, let view = page.documentView as? NSTextView else { return }
    let style = NSMutableParagraphStyle()
    style.lineSpacing = 4
    style.paragraphSpacing = 6
    let value = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor.white, .paragraphStyle: style])
    let width = min(600, fit), most = max(200, (Displays.at(CGPoint(x: area.midX, y: area.midY))?.height ?? 900) * 0.5)
    let height = min(most, ceil(value.boundingRect(with: NSSize(width: width, height: 9000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 4)
    let size = NSSize(width: width + 2 * Captions.side, height: height + 2 * Captions.edge + Captions.under)
    area = CGRect(x: (area.midX - size.width / 2).rounded(), y: area.minY, width: size.width, height: size.height)
    var frame = area
    if testing != nil { frame.origin.x = 2 - frame.width }
    panel.setFrame(frame, display: false)
    root.frame = NSRect(origin: .zero, size: size)
    box = CGRect(x: 0, y: 0, width: size.width, height: size.height - Captions.under)
    glass.frame = box
    glass.layer?.cornerRadius = 26
    page.frame = box.insetBy(dx: Captions.side, dy: Captions.edge)
    view.frame = NSRect(origin: .zero, size: page.contentSize)
    view.textStorage?.setAttributedString(value)
    bar.setFrameOrigin(NSPoint(x: ((size.width - bar.frame.width) / 2).rounded(), y: box.maxY + 9))
  }

  func dismiss() {
    timer?.invalidate()
    timer = nil
    guard visible else { return }
    visible = false
    hovered = false
    NSAnimationContext.runAnimationGroup({ $0.duration = 0.24; panel.animator().alphaValue = 0 }, completionHandler: { [weak self] in
      guard let self, !self.visible else { return }
      self.panel.orderOut(nil)
      self.unpin()
      self.layers.flatMap { $0 }.forEach { $0.removeFromSuperlayer() }
      self.layers = []
      self.pace = CaptionPace()
    })
    panel.ignoresMouseEvents = true
  }
  private func unpin() {
    guard kept else { return }
    kept = false
    page?.removeFromSuperview()
    page = nil
    lines.isHidden = false
    keep.isHidden = false
    keep.setFrameOrigin(NSPoint(x: copy.frame.maxX + 6, y: 0))
    shut.setFrameOrigin(NSPoint(x: keep.frame.maxX + 6, y: 0))
    bar.setFrameSize(NSSize(width: shut.frame.maxX, height: 24))
    bar.alphaValue = 0
    panel.isMovableByWindowBackground = false
  }
  func close() { timer?.invalidate(); timer = nil; visible = false; panel.orderOut(nil) }
}
