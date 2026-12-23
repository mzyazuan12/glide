import Foundation

// Anchor the top edge below both the camera and the menu bar. Use global
// coordinates because a secondary display can be above or left of the main one.
enum Notch {
  static func isAnswer(task: String, text: String, actions: Int?) -> Bool {
    let answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !answer.isEmpty, !["done", "done.", "ok", "ok."].contains(answer.lowercased()) else { return false }
    return answer.count > 90 || answer.contains("\n") || actions == 0 || task.contains("?") ||
      task.range(of: #"\b(who|what|why|where|when|how|which|explain|summari[sz]e|tell me|describe|do you know|do I|am I|is my|are my)\b"#,
                 options: [.caseInsensitive, .regularExpression]) != nil
  }

  static func frame(display: CGRect, visible: CGRect, inset: CGFloat, size: CGSize) -> CGRect {
    let top = min(display.maxY - max(inset, 0), visible.maxY)
    let width = min(size.width, visible.width)
    let height = min(size.height, max(0, top - visible.minY))
    let left = min(max(visible.minX, (display.midX - width / 2).rounded()), visible.maxX - width)
    return CGRect(x: left, y: top - height, width: width, height: height)
  }
}
