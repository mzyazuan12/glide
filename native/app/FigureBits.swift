// Sparks, dust, hearts and bubbles. Few, short lived, and moved by weight and air like
// real ones. They stay where they were made while the figure goes on.

import Foundation
import simd

struct Bits {
  enum Kind: Float { case glint = 0, dust, heart, ring, bubble, confetti, star, z, bead, arc, petal, pixel, spark, drop, paw, smoke, moon, door, rune }
  private struct Bit {
    var kind: Kind, place: V3, speed: V3, size: Float, grows: Float, color: V3, clear: Float
    var turned: Float, spin: Float, fall: Float, air: Float, age: Float, life: Float, sway: Float
  }
  private var all: [Bit] = []
  private var dice = Dice(7)
  var still: Bool { all.isEmpty }
  mutating func clear() { all = [] }

  // `fall`: units per second, squared; negative rises. `air`: how fast it is slowed down.
  mutating func add(_ kind: Kind, _ place: V3, _ speed: V3 = V3(), size: Float, grows: Float = 0, color: V3, clear: Float = 1, life: Float = 0.7, fall: Float = 0, air: Float = 2, turned: Float = 0, spin: Float = 0, sway: Float = 0, late: Float = 0) {
    guard all.count < 80 else { return }
    all.append(Bit(kind: kind, place: place, speed: speed, size: size, grows: grows, color: color, clear: clear, turned: turned, spin: spin, fall: fall, air: air, age: -late, life: life, sway: sway))
  }
  // Out of a point in all directions, none of them alike.
  mutating func burst(_ kind: Kind, _ count: Int, _ place: V3, speed: ClosedRange<Float>, from: Float = 0, to: Float = 360, size: ClosedRange<Float>, colors: [V3], life: ClosedRange<Float>, fall: Float = 0, air: Float = 3, spin: Float = 0, clear: Float = 1) {
    for i in 0..<count {
      let way = deg(from + (to - from) * (Float(i) + dice.roll(0.15, 0.85)) / Float(count)), quick = dice.roll(speed.lowerBound, speed.upperBound)
      add(kind, place, V3(cos(way) * quick, sin(way) * quick, dice.roll(-0.3, 0.5) * quick * 0.5), size: dice.roll(size.lowerBound, size.upperBound), color: colors[i % colors.count], clear: clear, life: dice.roll(life.lowerBound, life.upperBound), fall: fall, air: air, turned: dice.roll(-0.4, 0.4), spin: dice.roll(-spin, spin), late: dice.roll(0, 0.04))
    }
  }
  // `shift`: how far the figure, and with it the space it lives in, went since the last time.
  mutating func step(_ time: Float, shift: V3) {
    guard !all.isEmpty else { return }
    for i in all.indices {
      all[i].place -= shift
      all[i].age += time
      guard all[i].age > 0 else { continue }
      all[i].speed.y -= all[i].fall * time
      all[i].speed *= exp(-all[i].air * time)
      all[i].place += all[i].speed * time
      if all[i].sway > 0 { all[i].place.x += cos(all[i].age * 5 + all[i].turned * 9) * all[i].sway * time }
      all[i].turned += all[i].spin * time
      all[i].size += all[i].grows * time
    }
    all.removeAll { $0.age >= $0.life }
  }
  func data() -> [BitData] {
    all.compactMap { bit in
      guard bit.age > 0 else { return nil }
      let part = bit.age / bit.life
      // In at once, out softly; solid things get smaller instead of see-through.
      let solid = [.heart, .star, .glint, .confetti, .petal, .pixel, .spark, .drop, .paw, .moon, .door, .rune].contains(bit.kind)
      let show = ramp(0, 0.08, part) * (1 - ramp(solid ? 0.7 : 0.25, 1, part)), small = solid ? ramp(-0.06, 0.16, part) * (1 - ramp(0.55, 1, part) * 0.75) : 1
      return BitData(place: SIMD4(bit.place, max(bit.size * small, 0)), color: SIMD4(bit.color, bit.clear * show), more: SIMD4(bit.kind == .spark ? atan2(bit.speed.y, bit.speed.x) : bit.turned, bit.kind.rawValue, bit.kind == .spark ? 1.6 : 0, part))
    }
  }
}
