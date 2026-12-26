// A figure's mesh and its joints, as native/plain/arrow.py writes them (.fig files).

import Foundation
import Metal
import simd

struct FigureModel {
  struct Joint: Decodable { let name: String, at: [Float], parent: Int; var place: V3 { V3(at[0], at[1], at[2]) } }
  struct Part: Decodable { let name: String, kind: String, first: Int, count: Int, base: Int, vertices: Int }
  private struct Head: Decodable { let joints: [Joint], parts: [Part], low: [Float], high: [Float] }
  static let stride = 40

  let joints: [Joint], parts: [Part], rest: [V3]
  let points: MTLBuffer, faces: MTLBuffer

  static let folder: URL = ProcessInfo.processInfo.environment["GLIDE_FIGURES"].map { URL(fileURLWithPath: $0) } ?? (Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")).appendingPathComponent("figures")

  init?(_ name: String, _ device: MTLDevice) {
    guard let data = try? Data(contentsOf: FigureModel.folder.appendingPathComponent(name + ".fig"), options: .mappedIfSafe), data.count > 20, data.prefix(4) == Data("GFIG".utf8) else { return nil }
    func number(_ at: Int) -> Int { Int(data[at]) | Int(data[at + 1]) << 8 | Int(data[at + 2]) << 16 | Int(data[at + 3]) << 24 }
    let text = number(8), vertices = number(12), indices = number(16), body = 20 + text, split = body + vertices * FigureModel.stride
    guard number(4) == 1, data.count == split + indices * 2, let head = try? JSONDecoder().decode(Head.self, from: data[20..<body]) else { return nil }
    let made: (MTLBuffer, MTLBuffer)? = data.withUnsafeBytes { raw in
      guard let start = raw.baseAddress, let a = device.makeBuffer(bytes: start + body, length: split - body, options: .storageModeShared), let b = device.makeBuffer(bytes: start + split, length: indices * 2, options: .storageModeShared) else { return nil }
      return (a, b)
    }
    guard let made else { return nil }
    joints = head.joints
    parts = head.parts
    rest = head.joints.map(\.place)
    points = made.0
    faces = made.1
  }
  func joint(_ name: String) -> Int { joints.firstIndex { $0.name == name } ?? 0 }
}

// Where the joints are now. Every joint has its place and its turn in the figure's own space.
struct Bones {
  let rest: [V3]
  var place: [V3], turn: [Turn], size: [V3]
  init(_ rest: [V3]) { self.rest = rest; place = rest; turn = rest.map { _ in .none }; size = rest.map { _ in V3(1, 1, 1) } }
  // The place of something that hangs on a joint, given where it is in the model at rest.
  func at(_ joint: Int, _ point: V3) -> V3 { place[joint] + turn[joint].act((point - rest[joint]) * size[joint]) }
  mutating func hang(_ joint: Int, on parent: Int, _ own: Turn = .none) { place[joint] = at(parent, rest[joint]); turn[joint] = turn[parent] * own }
  // For the vertex shader: three rows for each joint, all moved by `whole`.
  func rows(_ whole: simd_float4x4) -> [SIMD4<Float>] {
    var out: [SIMD4<Float>] = []
    out.reserveCapacity(rest.count * 3)
    for i in rest.indices {
      let r = simd_float3x3(turn[i]), s = size[i], a = r.columns.0 * s.x, b = r.columns.1 * s.y, c = r.columns.2 * s.z
      let from = place[i] - (a * rest[i].x + b * rest[i].y + c * rest[i].z)
      let m = whole * simd_float4x4(SIMD4(a, 0), SIMD4(b, 0), SIMD4(c, 0), SIMD4(from, 1)), t = m.transpose
      out.append(t.columns.0); out.append(t.columns.1); out.append(t.columns.2)
    }
    return out
  }
}
