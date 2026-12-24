// Where the notch is and how large it gets. Plain numbers, so that tests can
// check them: no windows and no screens in here.
//
// The shape always hangs from the very top edge of the display. On a Mac with a
// camera housing it is exactly as high as that and lies around it; anywhere else
// it is as high as the menu bar and sits in the middle of it.

import CoreGraphics
import Foundation

struct Notch: Equatable {
  let display: CGRect
  let cameraWidth: CGFloat
  let header: CGFloat
  let center: CGFloat
  let attached: Bool // there is a camera to lie around

  init(display: CGRect, visible: CGRect, inset: CGFloat, left: CGRect? = nil, right: CGRect? = nil, builtIn: Bool = false) {
    self.display = display
    if let left, let right, !left.isEmpty, !right.isEmpty,
       right.minX > left.maxX, right.minX - left.maxX < display.width / 2 {
      cameraWidth = right.minX - left.maxX
      center = (left.maxX + right.minX) / 2
      header = inset > 0 ? inset : max(left.height, right.height)
      attached = true
    } else {
      // At login the menu bar can be available before the safe-area API.
      // Only infer a camera on the built-in panel, never on a large external menu.
      let bar = display.maxY - visible.maxY
      let height = inset > 0 ? inset : (builtIn && (32...46).contains(bar) ? bar : 0)
      attached = height > 0
      cameraWidth = attached ? min(220, max(154, (display.width * 0.107).rounded())) : 0
      center = display.midX
      header = attached ? height : min(32, max(24, bar))
    }
  }

  // ── Sizes ──

  static let pocket: CGFloat = 34      // on each side of the camera while it rests
  static let wing: CGFloat = 112       // and while it says something there
  static let open: CGFloat = 468       // the panel
  // Without a camera the two sides still stay apart a little.
  var gap: CGFloat { attached ? cameraWidth : 34 }
  var rest: CGSize { CGSize(width: gap + 2 * Notch.pocket, height: header) }
  var strip: CGSize { CGSize(width: gap + 2 * Notch.wing, height: header) }
  // `row`: what stands below the camera.
  func size(row: CGSize) -> CGSize {
    guard row.height > 0 else { return CGSize(width: max(rest.width, row.width), height: header) }
    return CGSize(width: min(max(strip.width, row.width), display.width - 24), height: min(header + row.height, display.height - 40))
  }
  // The most a page may take of this display.
  var room: CGFloat { max(260, min(620, display.height * 0.62)) - header }

  func frame(_ size: CGSize) -> CGRect {
    let width = min(size.width, display.width), height = min(size.height, display.height)
    let x = min(max(display.minX, center - width / 2), display.maxX - width)
    return CGRect(x: x, y: display.maxY - height, width: width, height: height)
  }

  // ── The outline ──

  // Rounder the further it is open, without a step anywhere, so the corners
  // belong to the height and never have an animation of their own.
  private func openness(_ height: CGFloat) -> CGFloat { let t = min(1, max(0, (height - header) / 150)); return t * (2 - t) }
  func corner(_ height: CGFloat) -> CGFloat { min(height / 2, 10 + 20 * openness(height)) }
  // The hollow curves by which it leaves the top edge.
  func shoulder(_ height: CGFloat) -> CGFloat { 6 + 5 * openness(height) }

  // Where the pointer lives while it is at home, in screen coordinates.
  var tip: CGPoint { let at = frame(rest); return CGPoint(x: at.minX + Notch.pocket / 2 - 5, y: at.midY + 7) }

  // ── Answers ──

  // Something to read, rather than "Done".
  static func isAnswer(task: String, text: String, actions: Int?) -> Bool {
    let answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !answer.isEmpty, !["done", "done.", "ok", "ok."].contains(answer.lowercased()) else { return false }
    return answer.count > 90 || answer.contains("\n") || actions == 0 || task.contains("?") ||
      task.range(of: #"\b(who|what|why|where|when|how|which|explain|summari[sz]e|tell me|describe|do you know|do I|am I|is my|are my)\b"#,
                 options: [.caseInsensitive, .regularExpression]) != nil
  }
}
