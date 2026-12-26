// The numbers behind the figures: springs that never blow up, chains that swing
// behind, legs that reach a place, and steps. Nothing in here knows about a screen,
// so tests can run all of it.

import Foundation
import simd

typealias V2 = SIMD2<Float>
typealias V3 = SIMD3<Float>
typealias Turn = simd_quatf

func clamp(_ value: Float, _ low: Float = 0, _ high: Float = 1) -> Float { min(high, max(low, value)) }
func mix(_ a: Float, _ b: Float, _ part: Float) -> Float { a + (b - a) * part }
func ramp(_ a: Float, _ b: Float, _ value: Float) -> Float { let t = clamp((value - a) / (b - a)); return t * t * (3 - 2 * t) } // smoothly from 0 at a to 1 at b
func wave(_ turns: Float) -> Float { sin(turns * 2 * .pi) }
func deg(_ value: Float) -> Float { value * .pi / 180 }
// How much of the way to a goal is gone after a time, the same at every frame rate.
func ease(_ time: Float, _ seconds: Float) -> Float { 1 - exp(-time / max(seconds, 1e-4)) }

extension simd_quatf {
  static let none = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
  init(x: Float) { self.init(angle: x, axis: V3(1, 0, 0)) }
  init(y: Float) { self.init(angle: y, axis: V3(0, 1, 0)) }
  init(z: Float) { self.init(angle: z, axis: V3(0, 0, 1)) }
  // The shortest turn from one direction to another; also for opposite ones.
  static func from(_ a: V3, to b: V3) -> simd_quatf {
    let a = simd_normalize(a), b = simd_normalize(b), d = simd_dot(a, b)
    if d < -0.9999 { return simd_quatf(angle: .pi, axis: simd_normalize(simd_cross(a, abs(a.x) < 0.9 ? V3(1, 0, 0) : V3(0, 1, 0)))) }
    let c = simd_cross(a, b)
    return simd_normalize(simd_quatf(ix: c.x, iy: c.y, iz: c.z, r: 1 + d))
  }
}

// A value on a spring, solved exactly instead of in small steps: it costs the same at
// every frame rate and cannot blow up. `swing`: how long one swing takes in seconds.
// `held`: 1 comes to rest without overshooting, less swings past.
struct Sway {
  var value: Float, goal: Float, speed: Float = 0
  var swing: Float, held: Float
  init(_ value: Float = 0, _ swing: Float = 0.3, _ held: Float = 1) { self.value = value; goal = value; self.swing = swing; self.held = held }
  mutating func step(_ time: Float) {
    guard time > 0 else { return }
    let w = 2 * Float.pi / swing, x = value - goal, d = min(held, 0.9999), r = w * sqrt(1 - d * d), fade = exp(-d * w * time)
    let c = cos(r * time), s = sin(r * time), b = (speed + d * w * x) / r
    value = goal + fade * (x * c + b * s)
    speed = fade * (speed * c - (w * x + d * speed) * w / r * s)
    if still { value = goal; speed = 0 }
  }
  mutating func to(_ goal: Float, _ time: Float) { self.goal = goal; step(time) }
  mutating func jump(_ to: Float) { value = to; goal = to; speed = 0 }
  mutating func kick(_ by: Float) { speed += by }
  var still: Bool { abs(goal - value) < 0.0012 && abs(speed) < 0.012 }
}

// Where a foot is in its step. `turn` counts steps; the first part of each is on the ground.
struct Step {
  var along: Float, lift: Float, down: Bool // -0.5 (behind) to 0.5 (in front), 0 to 1
  init(_ turn: Float, ground: Float) {
    let part = turn - floor(turn)
    if part < ground { along = 0.5 - part / ground; lift = 0; down = true } else {
      let t = (part - ground) / (1 - ground), s = t * t * (3 - 2 * t)
      along = s - 0.5; lift = sin(.pi * t) * (1 - 0.25 * t); down = false
    }
  }
}

// Points of an animation: a value at a time, reached softly. Overshoot is written down, not hoped for.
struct Keys {
  private let all: [(at: Float, value: Float)]
  init(_ all: (Float, Float)...) { self.all = all.map { (at: $0.0, value: $0.1) } }
  func at(_ time: Float) -> Float {
    guard let first = all.first, let last = all.last else { return 0 }
    if time <= first.at { return first.value }
    if time >= last.at { return last.value }
    let i = all.lastIndex { $0.at <= time }!, a = all[i], b = all[i + 1], t = (time - a.at) / (b.at - a.at)
    // Through the points with the slope of their neighbours, but flat where the way turns around.
    func slope(_ k: Int) -> Float {
      guard k > 0, k < all.count - 1 else { return 0 }
      let l = (all[k].value - all[k - 1].value) / (all[k].at - all[k - 1].at), r = (all[k + 1].value - all[k].value) / (all[k + 1].at - all[k].at)
      return l * r <= 0 ? 0 : 2 * l * r / (l + r)
    }
    let w = b.at - a.at, t2 = t * t, t3 = t2 * t
    let from = (2 * t3 - 3 * t2 + 1) * a.value + (t3 - 2 * t2 + t) * w * slope(i)
    return from + (3 * t2 - 2 * t3) * b.value + (t3 - t2) * w * slope(i + 1)
  }
  var end: Float { all.last?.at ?? 0 }
}

// Quiet random numbers that are the same in every run: for tests, and for calm noise.
struct Dice {
  private var state: UInt64
  init(_ seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }
  mutating func roll() -> Float { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return Float(state >> 40) / Float(1 << 24) }
  mutating func roll(_ low: Float, _ high: Float) -> Float { low + (high - low) * roll() }
}
func drift(_ x: Float, _ seed: Float = 0) -> Float { // smooth, about -1 to 1
  (sin(x * 1.0 + seed) + 0.6 * sin(x * 1.93 + seed * 2.3 + 1.7) + 0.35 * sin(x * 3.71 + seed * 0.7 + 4.1)) / 1.6
}
