import Foundation

// Screen coordinates are global, even when the built-in display is secondary.
// Keep both controls outside the actual camera exclusion area.
struct Notch: Equatable {
  let display: CGRect
  let visible: CGRect
  let cameraWidth: CGFloat
  let header: CGFloat
  let center: CGFloat
  let attached: Bool

  init(display: CGRect, visible: CGRect, inset: CGFloat, left: CGRect? = nil, right: CGRect? = nil, builtIn: Bool = false) {
    self.display = display
    self.visible = visible
    if let left, let right, !left.isEmpty, !right.isEmpty,
       right.minX > left.maxX, right.minX - left.maxX < display.width / 2 {
      cameraWidth = right.minX - left.maxX
      center = (left.maxX + right.minX) / 2
      header = max(28, inset, left.height, right.height)
      attached = true
    } else {
      // At login the menu bar can be available before the safe-area API.
      // Only infer a camera on the built-in panel, never on a large external menu.
      let bar = display.maxY - visible.maxY
      let height = inset > 0 ? inset : (builtIn && (32...46).contains(bar) ? bar : 0)
      attached = height > 0
      cameraWidth = attached ? min(220, max(154, (display.width * 0.122).rounded())) : 0
      center = display.midX
      header = attached ? max(28, height) : 36
    }
  }

  var compact: CGSize { CGSize(width: cameraWidth + (attached ? 88 : 84), height: header) }
  func size(for row: CGSize) -> CGSize {
    guard row != .zero else { return compact }
    return CGSize(width: max(compact.width, row.width + 48, 368), height: header + row.height + 14)
  }
  func frame(_ size: CGSize) -> CGRect {
    let area = attached ? display : visible
    let top = area.maxY - (attached ? 0 : 6)
    let width = min(size.width.rounded(), area.width)
    let height = min(size.height.rounded(), max(0, top - area.minY))
    let x = min(max(area.minX, (center - width / 2).rounded()), area.maxX - width)
    return CGRect(x: x, y: top - height, width: width, height: height)
  }
  var target: CGRect { frame(compact).insetBy(dx: -14, dy: -24).intersection(display) }
  var tip: CGPoint {
    let rect = frame(compact)
    return CGPoint(x: rect.minX + Self.inset - 7, y: rect.midY + 8)
  }
  static let inset: CGFloat = 25

  static func isAnswer(task: String, text: String, actions: Int?) -> Bool {
    let answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !answer.isEmpty, !["done", "done.", "ok", "ok."].contains(answer.lowercased()) else { return false }
    return answer.count > 90 || answer.contains("\n") || actions == 0 || task.contains("?") ||
      task.range(of: #"\b(who|what|why|where|when|how|which|explain|summari[sz]e|tell me|describe|do you know|do I|am I|is my|are my)\b"#,
                 options: [.caseInsensitive, .regularExpression]) != nil
  }

}
