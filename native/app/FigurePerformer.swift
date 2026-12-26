// What every figure can do, and what it is told for every picture.

import Foundation
import simd

// One picture's worth of news from the outside.
struct Cue {
  var carried = V2()          // how fast it is being moved, points a second, y up
  var unit: Float = 62        // points for one unit of the figure
  var look = V2(-40, 30)      // from the figure to your mouse, in points, y up
  var heads = V2()            // from its exact place to where it is going, in points, y up
  var side: Float = -1        // the mouse is on its left (-1) or right (1)
  var listens = false, thinks = false, works = false, asleep = false
  var calm = false            // less movement: nothing jumps, spins or flies
  var level: Float = 0        // how loud the voice is
  var turned: Float = 0       // somebody turns it round with the mouse
}
enum Act: String { case greet, press, done, failed, wake, idle }

class Performer {
  let shape: Shape
  var bits = Bits()
  var clock: Float = 0
  var dice = Dice(UInt64.random(in: 1...9_999_999))
  private(set) var act: Act?, since: Float = 0
  init(_ shape: Shape) { self.shape = shape }

  // For subclasses.
  func begun(_ act: Act) {}
  func length(of act: Act) -> Float { 1 }
  func pose(_ time: Float, _ cue: Cue) {}
  func paint(_ brush: Brush, _ look: Palette) {}
  var resting: Bool { true }
  var holds: Bool { !shape.plain } // the small arrow, while it works
  var fresh: Bool { true }             // it looks different from the last picture
  func square(_ unit: Float, _ scale: CGFloat) -> Int? { nil } // made of squares, so many pixels each
  var smooth: Bool { false }           // drawn with every tick on its way, not with every second one
  // From the exact place it stands for (its tip, or the upper left corner of it) to the middle of
  // its world, in its own units, y up: beside the mouse and while it works. And how large it is.
  var stands: V2 { V2() }
  var working: V2 { V2() }
  var reach: CGSize { CGSize(width: 1, height: 1) }
  // How much room it and what flies off it need around that place: left, right, up, down.
  var room: SIMD4<Float> { SIMD4(0.9, 1.95, 1.1, 1.25) }

  // Places it in a picture of its own, as large as fits.
  func frame(_ sight: inout Sight, _ fill: Float = 0.90) {
    let w = Float(sight.size.width), h = Float(sight.size.height)
    sight.unit = min(w / Float(reach.width), h / Float(reach.height)) * fill
    sight.middle = V2(w / 2, h / 2) + V2(-Float(reach.width) / 2 + stands.x, Float(reach.height) / 2 + stands.y) * sight.unit
  }

  // ── The arrow it holds while it works ──
  // Whatever a figure looks like, what it points at is the tip of a small arrow, exactly.
  private var arrow: PointerPerformer?, arrives = Sway(0, 0.24, 0.72), hot = V2()
  private(set) var sight = Sight(size: CGSize(width: 1, height: 1), scale: 1, unit: 1, middle: V2())
  var tools: Float { 0.44 } // its size, of the figure's own unit
  private var tool: Sight { var out = sight; out.unit = sight.unit * tools; out.middle = hot; out.tilt = 0; return out }
  // Before every moment: how it will be seen, and where in that picture the exact point is.
  func prepare(_ sight: Sight, hot: V2) { self.sight = sight; self.hot = hot }
  // Where its hand has to be, in its own world.
  var grip: V3? { guard let arrow, arrives.value > 0.01 else { return nil }; return sight.place(tool.shown(arrow.tail), z: 0.16) }
  // The same in the picture itself, in its points.
  var gripShown: V2? { guard let arrow, arrives.value > 0.01 else { return nil }; return tool.shown(arrow.tail) }
  func paintTool(_ brush: Brush, _ look: Palette) {
    guard let arrow, arrives.value > 0.01 else { return }
    let own = brush.sight
    brush.look(tool)
    arrow.paint(brush, look)
    brush.look(own)
  }

  // Only what one knows it by, for the smallest pictures.
  func closeup(_ sight: inout Sight) { frame(&sight, 0.98) }

  func play(_ act: Act) {
    if self.act != nil { cut() }
    self.act = act
    since = 0
    begun(act)
    if act == .press { arrow?.play(.press) }
  }
  func hush() { if act != nil { cut(); act = nil } }
  func cut() {} // something ends before its time: go on from here, softly
  func step(_ time: Float, _ cue: Cue) {
    clock += time
    if let act { since += time; if since >= length(of: act) { self.act = nil } }
    bits.step(time, shift: V3(cue.carried * time / cue.unit, 0))
    if holds {
      if cue.works && arrow == nil { arrow = PointerPerformer() }
      arrives.to(cue.works ? 1 : 0, time)
      if arrives.value <= 0.01 && !cue.works { arrow = nil }
      if let arrow { var its = cue; its.unit *= tools; its.listens = false; its.thinks = false; its.asleep = false; its.works = true; arrow.fade = clamp(arrives.value); arrow.step(time, its) }
    }
    pose(time, cue)
  }
  // Nothing on it moves any more.
  var still: Bool { act == nil && bits.still && resting && arrives.still && (arrow?.still ?? true) }
  // A calm second, for a picture that stays.
  func settle(_ cue: Cue, _ seconds: Float = 3) { for _ in 0..<Int(seconds * 60) { step(1 / 60, cue) } }
  func rewind() { act = nil; since = 0; clock = 0; bits.clear() }
}
