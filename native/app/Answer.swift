import AppKit

// A final answer stays readable until dismissed or the next task begins.
// No key focus is taken from the app under Glide when a result arrives.
final class AnswerPanel {
  private let panel = BubblePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  private let body = NSTextView(), scroll = NSScrollView()
  private let heading = NSTextField(labelWithString: "Glide")
  private let copy = Pill("Copy", small: true), close = Pill("Close", small: true)
  private let content = NSView()
  private var screen: NSScreen? { Companion.screen(at: NSEvent.mouseLocation) }

  init() {
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.isReleasedWhenClosed = false
    panel.level = testing == nil ? .floating : .normal
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.isMovableByWindowBackground = true
    panel.title = "Glide answer"
    panel.setContentSize(NSSize(width: 480, height: 150))
    content.frame = NSRect(origin: .zero, size: panel.frame.size)
    panel.contentView = glass(around: content, radius: 22)
    content.autoresizingMask = [.width, .height]
    heading.font = .systemFont(ofSize: 14, weight: .bold)
    heading.sizeToFit()
    body.isEditable = false
    body.isSelectable = true
    body.isHorizontallyResizable = false
    body.isVerticallyResizable = true
    body.drawsBackground = false
    body.textContainerInset = .zero
    body.textContainer?.lineFragmentPadding = 0
    body.textContainer?.widthTracksTextView = true
    body.autoresizingMask = [.width]
    body.setAccessibilityLabel("Answer")
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = body
    [heading, copy, close, scroll].forEach { content.addSubview($0) }
    copy.press = { [weak self] in
      guard let self else { return }
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(self.body.string, forType: .string)
    }
    close.press = { [weak self] in self?.dismiss() }
  }

  // A user may move, select, scroll or dismiss the answer mid-stream.
  func show(_ text: String, continuing: Bool = false) -> Bool {
    if continuing && !panel.isVisible { return true }
    let selection = body.selectedRange()
    let offset = scroll.contentView.bounds.origin
    let anchor = panel.frame
    let virtual = testing == nil ? nil : NSRect(x: 0, y: 0, width: 1280, height: 800)
    guard let area = ((continuing ? panel.screen : nil)?.visibleFrame ?? screen?.visibleFrame ?? virtual)?.insetBy(dx: 18, dy: 18) else { return false }
    let width = continuing ? anchor.width : min(560, area.width)
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineSpacing = 4
    paragraph.lineBreakMode = .byWordWrapping
    let value = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 17),
      .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
    let fit = value.boundingRect(with: NSSize(width: width - 64, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
    let height = min(max(112, ceil(fit.height) + 84), area.height * 0.6)
    let x = testing == nil ? (area.midX - width / 2).rounded() : 2 - width
    let y = continuing ? max(area.minY, anchor.maxY - height) : (area.midY - height * 0.4).rounded()
    panel.setFrame(NSRect(x: continuing ? anchor.minX : x, y: y, width: width, height: height), display: false)
    heading.setFrameOrigin(NSPoint(x: 23, y: height - 35))
    close.setFrameOrigin(NSPoint(x: width - 18 - close.frame.width, y: height - 39))
    copy.setFrameOrigin(NSPoint(x: close.frame.minX - 8 - copy.frame.width, y: height - 39))
    scroll.frame = NSRect(x: 23, y: 20, width: width - 46, height: height - 76)
    body.frame = NSRect(origin: .zero, size: scroll.contentSize)
    body.textStorage?.setAttributedString(value)
    body.sizeToFit()
    if continuing {
      if NSMaxRange(selection) <= value.length { body.setSelectedRange(selection) }
      scroll.contentView.scroll(to: offset)
      scroll.reflectScrolledClipView(scroll.contentView)
      return true
    }
    body.setSelectedRange(NSRange(location: 0, length: 0))
    body.scrollToBeginningOfDocument(nil)
    if testing == nil { panel.orderFrontRegardless() } else { panel.orderBack(nil) }
    return panel.isVisible
  }

  func dismiss() { panel.orderOut(nil); body.string = "" }
}
