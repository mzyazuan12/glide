// The pointer of a Glide you build yourself: a flat arrow, as every Mac has one. The
// pointers of the ready-made app are not in this repository; build.sh takes them instead
// of this folder when they are there.

import Foundation
import simd

final class PointerPerformer: Performer {
  private var model: FigureModel?, size = Sway(1, 0.12, 0.7), dim = Sway(0, 0.4, 1), at = matrix_identity_float4x4
  var fade: Float = 1 // as a tool in somebody's hand it grows out of its tip
  init() { super.init(.arrow) }

  override var reach: CGSize { CGSize(width: 0.66, height: 1) }
  override var room: SIMD4<Float> { SIMD4(0.9, 1.4, 0.9, 1.4) }
  override var resting: Bool { size.still && dim.still }
  override func length(of act: Act) -> Float { 0.4 }
  override func begun(_ act: Act) { if act == .press { bits.add(.ring, V3(), size: 0.1, grows: 1.2, color: V3(1, 1, 1), life: 0.4) } }
  override func pose(_ time: Float, _ cue: Cue) {
    if model == nil { model = Gpu.shared()?.model("arrow") }
    size.to(act == .press ? 0.85 : cue.listens ? 1.05 + 0.15 * cue.level : 1, time)
    dim.to(cue.asleep || act == .failed ? 0.5 : 0, time)
    let s = size.value * mix(0.35, 1, fade)
    at = simd_float4x4(diagonal: SIMD4(s, s, s, 1))
  }
  var tail: V3 { let p = at * SIMD4(0.4, -0.97, 0, 1); return V3(p.x, p.y, p.z) }
  override func paint(_ brush: Brush, _ look: Palette) {
    guard let model else { return }
    var coat = look
    coat.set(1, SIMD4(0, 0, dim.value, 0))
    brush.coat(coat.coat)
    let rows = at.transpose
    brush.bones([rows.columns.0, rows.columns.1, rows.columns.2])
    for part in model.parts { brush.draw(model, part, .glass, DrawData(b: SIMD4(part.kind == "bezel" ? 1 : 0, 0, 0, 0)), cull: .none) }
    brush.bits(bits.data())
  }
}

extension Palette {
  // 0 the arrow, 3 its edge
  static let jewels = [Palette("black", "Black", show: 3, [0: "1A1A1A", 3: "FFFFFF"]), Palette("white", "White", show: 3, [0: "FFFFFF", 3: "1A1A1A"])]
}
