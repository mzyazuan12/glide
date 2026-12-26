// How things move: springs, the way beside your mouse, and flights. Only
// numbers in here, so that tests can run it without a screen.

import CoreGraphics
import Foundation

// A value that follows its goal like something on a spring.
struct Spring {
  var value: CGFloat, goal: CGFloat, speed: CGFloat = 0
  var stiff: CGFloat, damp: CGFloat
  init(_ value: CGFloat, stiff: CGFloat = 320, damp: CGFloat = 30) { self.value = value; goal = value; self.stiff = stiff; self.damp = damp }
  // As designers say it: how long one swing takes, and how much of it is held back (1: no overshoot).
  init(_ value: CGFloat, response: CGFloat, damping: CGFloat) { self.init(value); feel(response, damping) }
  mutating func feel(_ response: CGFloat, _ damping: CGFloat) { let w = 2 * CGFloat.pi / response; stiff = w * w; damp = 2 * damping * w }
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

// The place beside the mouse: to the lower right of the arrow that macOS draws,
// and on its other side where the screen ends. All points count upwards.
struct Beside {
  private(set) var left = false, above = false
  static let gap: CGFloat = 5

  // `size`: what is drawn, hanging down and to the right from its tip. `cursor`: how large the user
  // has made the mouse pointer in System Settings, 1 to 4.
  // `near`: where it is now, for somebody who runs to the nearer side and never through your mouse.
  mutating func tip(mouse: CGPoint, size: CGSize, screen: CGRect, cursor: CGFloat = 1, near: CGFloat? = nil) -> CGPoint {
    let across = 12 * cursor + Beside.gap, down = 15 * cursor + Beside.gap, slack: CGFloat = 20
    // It changes sides at the edge and comes back a little later, so it never flickers between the two.
    let tight = mouse.x + across + size.width + (left && near == nil ? slack : 0) > screen.maxX - 4
    if let near {
      if near < mouse.x - 26 { left = true } else if near > mouse.x + 26 { left = false }
      if tight { left = true } else if mouse.x - Beside.gap - 3 - size.width < screen.minX + 2 { left = false }
    } else { left = tight }
    above = mouse.y - down - size.height - (above ? slack : 0) < screen.minY + 4
    let x = left ? mouse.x - Beside.gap - 3 - size.width : mouse.x + across
    let y = above ? mouse.y + Beside.gap + 3 + size.height : mouse.y - down
    return CGPoint(x: min(max(x, screen.minX + 2), screen.maxX - 2 - size.width), y: max(min(y, screen.maxY - 2), screen.minY + 2 + size.height))
  }
}

// One flight on a slight arc. The place it goes to may move while it is on its way.
struct Flight {
  let from: CGPoint
  var to: CGPoint
  let begun: Double, seconds: Double
  private let bow: CGFloat

  init(from: CGPoint, to: CGPoint, now: Double, seconds: Double? = nil) {
    let far = hypot(to.x - from.x, to.y - from.y)
    self.from = from
    self.to = to
    begun = now
    self.seconds = max(0.05, seconds ?? Flight.time(far))
    bow = min(64, far * 0.13) * (to.x < from.x ? -1 : 1) // always over the top, as a hand would throw it
  }

  // Further takes longer, but only by a little (Fitts).
  static func time(_ far: CGFloat) -> Double { min(0.62, max(0.2, 0.13 + 0.08 * log2(Double(far) / 40 + 1))) }

  func at(_ now: Double) -> (point: CGPoint, angle: CGFloat, swell: CGFloat, over: Bool) {
    let part = min(1, max(0, (now - begun) / seconds))
    let t = CGFloat(part * part * part * (10 - 15 * part + 6 * part * part)) // slow at both ends
    let dx = to.x - from.x, dy = to.y - from.y, far = max(1, hypot(dx, dy))
    let bend = CGPoint(x: (from.x + to.x) / 2 - dy / far * bow, y: (from.y + to.y) / 2 + dx / far * bow)
    let point = CGPoint(x: (1 - t) * (1 - t) * from.x + 2 * (1 - t) * t * bend.x + t * t * to.x,
                        y: (1 - t) * (1 - t) * from.y + 2 * (1 - t) * t * bend.y + t * t * to.y)
    let lift = CGFloat(sin(Double.pi * part)) * min(1, far / 300)
    return (point, dx / far * lift, 1 + 0.12 * lift, part >= 1)
  }
}

// Whether the pointer beside the mouse should be out of sight.
enum Veil {
  // It belongs beside the mouse in every app, also in full screen, also while somebody types.
  // Only a film or a game that has the whole display to itself is left alone, while the mouse rests.
  static func hides(fullScreen: Bool, playing: Bool, still: Double) -> Bool {
    fullScreen && playing && still > 3
  }
}
