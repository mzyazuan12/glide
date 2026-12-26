// The small stage the figures stand on: real meshes, lit and drawn by the graphics chip
// into a window one can see through. SceneKit does the same for three times the work,
// so this is only what Glide needs. Nothing is loaded before a figure is shown, and
// everything is given back when the last one is gone.

import AppKit
import ImageIO
import Metal
import QuartzCore
import simd

// ── The graphics chip ────────────────────────────────────────────────────

final class Gpu {
  // How something is drawn: the names of its two programs in the library.
  struct Pipe: Hashable {
    let points: String, colors: String
    init(_ points: String, _ colors: String) { self.points = points; self.colors = colors }
    static let glass = Pipe("figure_vertex", "figure_glass"), ground = Pipe("ground_vertex", "ground_shadow"), bits = Pipe("bit_vertex", "bit_fragment")
  }
  private static weak var living: Gpu?
  static func shared() -> Gpu? { if let living { return living }; let made = Gpu(); living = made; return made }

  let device: MTLDevice, queue: MTLCommandQueue
  private let library: MTLLibrary
  private var pipes: [Pipe: MTLRenderPipelineState] = [:], models: [String: FigureModel] = [:]
  let writes: MTLDepthStencilState, tests: MTLDepthStencilState, ignores: MTLDepthStencilState
  static let format = MTLPixelFormat.bgra8Unorm, samples = 4

  private init?() {
    // A Mac with two of them: the frugal one.
    let all = MTLCopyAllDevices()
    guard let device = all.first(where: \.isLowPower) ?? MTLCreateSystemDefaultDevice() ?? all.first, let queue = device.makeCommandQueue(maxCommandBufferCount: 3) else { return nil }
    self.device = device
    self.queue = queue
    let ready = FigureModel.folder.appendingPathComponent("figures.metallib"), source = try? String(contentsOf: FigureModel.folder.appendingPathComponent("figures.metal"), encoding: .utf8)
    if let library = try? device.makeLibrary(URL: ready) { self.library = library } else if let source, let library = try? device.makeLibrary(source: source, options: nil) { self.library = library } else { return nil }
    func depth(_ compare: MTLCompareFunction, _ write: Bool) -> MTLDepthStencilState { let d = MTLDepthStencilDescriptor(); d.depthCompareFunction = compare; d.isDepthWriteEnabled = write; return device.makeDepthStencilState(descriptor: d)! }
    writes = depth(.less, true)
    tests = depth(.lessEqual, false)
    ignores = depth(.always, false)
  }

  func pipe(_ kind: Pipe) -> MTLRenderPipelineState? {
    if let made = pipes[kind] { return made }
    let plan = MTLRenderPipelineDescriptor(), color = plan.colorAttachments[0]!
    plan.vertexFunction = library.makeFunction(name: kind.points)
    plan.fragmentFunction = library.makeFunction(name: kind.colors)
    plan.rasterSampleCount = Gpu.samples
    plan.depthAttachmentPixelFormat = .depth32Float
    color.pixelFormat = Gpu.format
    color.isBlendingEnabled = true
    color.sourceRGBBlendFactor = .one
    color.sourceAlphaBlendFactor = .one
    color.destinationRGBBlendFactor = .oneMinusSourceAlpha
    color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
    let made = try? device.makeRenderPipelineState(descriptor: plan)
    pipes[kind] = made
    return made
  }
  func model(_ name: String) -> FigureModel? {
    if let made = models[name] { return made }
    let made = FigureModel(name, device)
    models[name] = made
    return made
  }
}

// ── What the shaders are told (native/plain/figures.metal) ─────────────

struct FrameData { var clip = matrix_identity_float4x4, eye = SIMD4<Float>(), key = SIMD4<Float>(), more = SIMD4<Float>() }
struct DrawData { var a = SIMD4<Float>(), b = SIMD4<Float>() }
struct PoolData { var clear = SIMD4<Float>(0, 1, 1, 0); var p0 = SIMD4<Float>(), p1 = SIMD4<Float>(), p2 = SIMD4<Float>(), p3 = SIMD4<Float>(), p4 = SIMD4<Float>(), p5 = SIMD4<Float>(), p6 = SIMD4<Float>(), p7 = SIMD4<Float>() }
struct BitData { var place = SIMD4<Float>(), color = SIMD4<Float>(), more = SIMD4<Float>() }

// How a figure is seen: its unit in points, and where the middle of its world is in the
// picture, in points from the lower left. The camera looks down at it a little.
struct Sight {
  var size: CGSize, scale: CGFloat
  var unit: Float, middle: V2
  var tilt: Float = deg(9), far: Float = 6.5
  var night: Float = 0, fade: Float = 1

  private var turn: Turn { Turn(x: tilt) }
  // Where a place in the world is in the picture. The same sum as in the shader.
  func shown(_ point: V3) -> V2 { let q = turn.act(point), w = 1 - q.z / far; return middle + V2(q.x, q.y) * unit / w }
  // The place in the world, in the plane through its middle, that is drawn at a point.
  func place(_ point: V2, z: Float = 0) -> V3 { let q = (point - middle) / unit, at = turn.inverse.act(V3(q.x, q.y, 0)); return at + V3(0, 0, z) }
  func data(_ time: Float) -> FrameData {
    let w = Float(size.width), h = Float(size.height), r = simd_float3x3(turn), rows = r.transpose
    let x = rows.columns.0, y = rows.columns.1, z = rows.columns.2
    // clip.x = 2 / w * (middle.x * depth + unit * q.x) - depth, with depth = 1 - q.z / far
    let deep = SIMD4<Float>(-z / far, 1)
    let cx = SIMD4<Float>(x * unit, 0) * (2 / w) + deep * (2 * middle.x / w - 1)
    let cy = SIMD4<Float>(y * unit, 0) * (2 / h) + deep * (2 * middle.y / h - 1)
    let cz = SIMD4<Float>(z * -0.15, 0.5)
    var out = FrameData()
    out.clip = simd_float4x4(rows: [cx, cy, cz, deep])
    out.eye = SIMD4(turn.inverse.act(V3(0, 0, far)), unit * Float(scale))
    out.key = SIMD4(simd_normalize(V3(-0.50, 0.72, 0.62)), 1.18)
    out.more = SIMD4(time, night, fade, 0)
    return out
  }
}

// ── Drawing one picture ──────────────────────────────────────────────────

final class Brush {
  let gpu: Gpu, encoder: MTLRenderCommandEncoder
  private(set) var sight: Sight
  private let time: Float
  init(_ gpu: Gpu, _ encoder: MTLRenderCommandEncoder, _ sight: Sight, _ time: Float) { self.gpu = gpu; self.encoder = encoder; self.sight = sight; self.time = time; encoder.setFrontFacing(.counterClockwise); look(sight) }
  func look(_ sight: Sight) {
    self.sight = sight
    var data = sight.data(time)
    encoder.setVertexBytes(&data, length: MemoryLayout<FrameData>.stride, index: 1)
    encoder.setFragmentBytes(&data, length: MemoryLayout<FrameData>.stride, index: 1)
  }
  func coat(_ all: [SIMD4<Float>]) { all.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 2) } }
  func bones(_ rows: [SIMD4<Float>]) { rows.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 4) } }
  func mood(_ all: [SIMD4<Float>]) { all.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 5) } }

  func draw(_ model: FigureModel, _ part: FigureModel.Part, _ pipe: Gpu.Pipe, _ data: DrawData = DrawData(), copies: Int = 1, cull: MTLCullMode = .back, depth: MTLDepthStencilState? = nil) {
    guard let state = gpu.pipe(pipe) else { return }
    set(state, depth ?? gpu.writes, cull)
    if bound !== model.points { bound = model.points; encoder.setVertexBuffer(model.points, offset: 0, index: 0) }
    both(data)
    encoder.drawIndexedPrimitives(type: .triangle, indexCount: part.count, indexType: .uint16, indexBuffer: model.faces, indexBufferOffset: part.first * 2, instanceCount: copies, baseVertex: part.base, baseInstance: 0)
  }
  // What the encoder knows already it is not told again.
  private var state: MTLRenderPipelineState?, tested: MTLDepthStencilState?, culls = MTLCullMode.none
  var bound: MTLBuffer?
  func set(_ pipe: MTLRenderPipelineState, _ depth: MTLDepthStencilState, _ cull: MTLCullMode) {
    if state !== pipe { state = pipe; encoder.setRenderPipelineState(pipe) }
    if tested !== depth { tested = depth; encoder.setDepthStencilState(depth) }
    if culls != cull { culls = cull; encoder.setCullMode(cull) }
  }
  func forget() { state = nil; tested = nil; culls = .none; bound = nil } // somebody else has told the encoder things
  func both(_ data: DrawData) { var data = data; encoder.setVertexBytes(&data, length: 32, index: 3); encoder.setFragmentBytes(&data, length: 32, index: 3) }

  // Soft dark pools where something stands near the ground. x, z, radius, how dark.
  func shadow(_ pools: [SIMD4<Float>], stretch: V2 = V2(1, 1), lying: Bool = true, depth: Float = 0) {
    guard let state = gpu.pipe(.ground), !pools.isEmpty else { return }
    set(state, gpu.tests, .none)
    var data = PoolData(), all = Array(pools.prefix(8))
    data.clear = SIMD4(Float(all.count), stretch.x, stretch.y, 0)
    all += Array(repeating: SIMD4<Float>(0, 0, 1, 0), count: 8 - all.count)
    (data.p0, data.p1, data.p2, data.p3, data.p4, data.p5, data.p6, data.p7) = (all[0], all[1], all[2], all[3], all[4], all[5], all[6], all[7])
    encoder.setFragmentBytes(&data, length: MemoryLayout<PoolData>.stride, index: 2)
    let middle = pools.reduce(V2()) { $0 + V2($1.x, $1.y) } / Float(pools.count), wide = pools.map { simd_length(V2($0.x, $0.y) - middle) + $0.z * 1.85 / min(stretch.x, stretch.y) }.max() ?? 1
    both(DrawData(a: lying ? SIMD4(middle.x, depth, middle.y, wide) : SIMD4(middle.x, middle.y, depth, wide), b: SIMD4(0, 0, 0, lying ? 0 : 1)))
    encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
  }
  func bits(_ all: [BitData], behind: Bool = false) {
    guard let state = gpu.pipe(.bits), !all.isEmpty else { return }
    set(state, behind ? gpu.tests : gpu.ignores, .none)
    bound = nil // its own points go where a model's were
    let some = all.prefix(84) // as much as fits without a buffer of its own
    some.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 0) }
    encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: some.count)
  }
}

// The picture itself, with what it needs to have clean edges.
final class Canvas {
  let gpu: Gpu
  private var edges: MTLTexture?, depth: MTLTexture?
  private(set) var size = CGSize.zero
  init(_ gpu: Gpu) { self.gpu = gpu }

  private func prepare(_ wide: Int, _ high: Int) {
    guard edges == nil || edges!.width != wide || edges!.height != high else { return }
    func texture(_ format: MTLPixelFormat) -> MTLTexture? {
      let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: wide, height: high, mipmapped: false)
      plan.textureType = .type2DMultisample
      plan.sampleCount = Gpu.samples
      plan.usage = .renderTarget
      plan.storageMode = gpu.device.supportsFamily(.apple1) ? .memoryless : .private
      return gpu.device.makeTexture(descriptor: plan)
    }
    edges = texture(Gpu.format)
    depth = texture(.depth32Float)
  }
  func draw(into target: MTLTexture, _ buffer: MTLCommandBuffer, _ sight: Sight, _ time: Float, _ paint: (Brush) -> Void) {
    prepare(target.width, target.height)
    let plan = MTLRenderPassDescriptor(), color = plan.colorAttachments[0]!
    color.texture = edges
    color.resolveTexture = target
    color.loadAction = .clear
    color.storeAction = .multisampleResolve
    color.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
    plan.depthAttachment.texture = depth
    plan.depthAttachment.loadAction = .clear
    plan.depthAttachment.storeAction = .dontCare
    guard let encoder = buffer.makeRenderCommandEncoder(descriptor: plan) else { return }
    paint(Brush(gpu, encoder, sight, time))
    encoder.endEncoding()
  }
  // One picture as an image, for places where nothing moves.
  func image(_ sight: Sight, _ time: Float = 0, _ paint: (Brush) -> Void) -> CGImage? {
    let wide = Int((sight.size.width * sight.scale).rounded()), high = Int((sight.size.height * sight.scale).rounded())
    let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Gpu.format, width: wide, height: high, mipmapped: false)
    plan.usage = [.renderTarget, .shaderRead]
    plan.storageMode = gpu.device.hasUnifiedMemory ? .shared : .managed
    guard let target = gpu.device.makeTexture(descriptor: plan), let buffer = gpu.queue.makeCommandBuffer() else { return nil }
    draw(into: target, buffer, sight, time, paint)
    if plan.storageMode == .managed, let copy = buffer.makeBlitCommandEncoder() { copy.synchronize(resource: target); copy.endEncoding() }
    buffer.commit()
    buffer.waitUntilCompleted()
    var bytes = [UInt8](repeating: 0, count: wide * high * 4)
    target.getBytes(&bytes, bytesPerRow: wide * 4, from: MTLRegionMake2D(0, 0, wide, high), mipmapLevel: 0)
    guard let data = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
    return CGImage(width: wide, height: high, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: wide * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
  }
}

// The layer figures are drawn into. It takes memory only for as long as it is there.
final class StageLayer: CAMetalLayer {
  private let canvas: Canvas?, began = CACurrentMediaTime()
  override init() {
    canvas = Gpu.shared().map(Canvas.init)
    super.init()
    device = canvas?.gpu.device
    pixelFormat = Gpu.format
    isOpaque = false
    framebufferOnly = true
    maximumDrawableCount = 2
    colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    anchorPoint = .zero
    actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "contentsScale": NSNull(), "sublayers": NSNull()]
  }
  override init(layer: Any) { canvas = nil; super.init(layer: layer) }
  required init?(coder: NSCoder) { nil }

  func draw(_ sight: Sight, _ paint: (Brush) -> Void) {
    guard let canvas, sight.size.width >= 1 else { return }
    let pixels = CGSize(width: (sight.size.width * sight.scale).rounded(), height: (sight.size.height * sight.scale).rounded())
    if contentsScale != sight.scale { contentsScale = sight.scale }
    if drawableSize != pixels { drawableSize = pixels }
    guard let picture = nextDrawable(), let buffer = canvas.gpu.queue.makeCommandBufferWithUnretainedReferences() else { return }
    canvas.draw(into: picture.texture, buffer, sight, Float(CACurrentMediaTime() - began), paint)
    buffer.present(picture)
    buffer.commit()
  }
}

// The same as a view, for pages.
final class StageView: NSView {
  private let stage = StageLayer()
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layerContentsRedrawPolicy = .never
    setAccessibilityElement(false)
  }
  required init?(coder: NSCoder) { nil }
  override func makeBackingLayer() -> CALayer { stage }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override var isOpaque: Bool { false }
  var sharp: CGFloat { window?.backingScaleFactor ?? 2 }
  func draw(_ sight: Sight, _ paint: (Brush) -> Void) { stage.draw(sight, paint) }
}
