// What Glide's pointer can be, and in which colours. How they look and move is
// not in this repository, except for a flat arrow (native/plain).

import AppKit
import ImageIO
import simd

enum Shape: String, CaseIterable {
  case liquid, swarm, pixels, aero, dream, cobra, cat, shiba, arrow
  var name: String { [.pixels: "Pixel flow", .cat: "Pixel cat"][self] ?? rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
  static let art: Set<Shape> = [.liquid, .swarm, .pixels, .aero, .dream] // made of sums
  var plain: Bool { self == .arrow || self == .cobra || Shape.art.contains(self) }
  // With the folder looks/ beside it build.sh adds the ready-made app's looks (-D LOOKS).
  #if LOOKS
  static let ready: [Shape] = allCases.filter { $0.there }
  func performer() -> Performer { look() ?? PointerPerformer() }
  #else
  static let ready: [Shape] = [.arrow]
  func performer() -> Performer { PointerPerformer() }
  #endif
  static let usual = ready.first ?? .arrow
  // How large its unit is, small, medium and large, in points. The cat's: squares of 1, 1.5 and 2 points.
  var units: [CGFloat] { self == .cobra ? [30, 40, 54] : plain ? [23, 29, 38] : self == .cat ? [27, 40.5, 54] : [30, 39, 54] }
  func make() -> Figure { Figure(self) }
}

// ── Colours ──────────────────────────────────────────────────────────────

struct Tint: Equatable {
  let red: CGFloat, green: CGFloat, blue: CGFloat
  init(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) { self.red = red; self.green = green; self.blue = blue }
  init?(hex: String) {
    let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
    guard digits.count == 6, let all = Int(digits, radix: 16) else { return nil }
    self.init(CGFloat(all >> 16 & 255) / 255, CGFloat(all >> 8 & 255) / 255, CGFloat(all & 255) / 255)
  }
  var hex: String { String(format: "%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded())) }
  func mixed(_ other: Tint, _ part: CGFloat) -> Tint { Tint(red + (other.red - red) * part, green + (other.green - green) * part, blue + (other.blue - blue) * part) }
  // In shadow a colour does not only get darker: yellow turns to orange, green to blue, blue to violet.
  func darker(_ part: CGFloat) -> Tint {
    var hue: CGFloat = 0, full: CGFloat = 0, bright: CGFloat = 0, clear: CGFloat = 0
    color.getHue(&hue, saturation: &full, brightness: &bright, alpha: &clear)
    guard full > 0.12 else { return Tint(red * part * 0.97, green * part * 0.98, blue * part * 1.02) }
    let turn: CGFloat = (0.06..<0.25).contains(hue) ? -0.05 : (0.25..<0.72).contains(hue) ? 0.03 : -0.02
    let made = NSColor(hue: (hue + turn * (1 - part) / 0.2 + 1).truncatingRemainder(dividingBy: 1), saturation: min(1, full * 1.06), brightness: bright * part, alpha: 1).usingColorSpace(.sRGB)!
    return Tint(made.redComponent, made.greenComponent, made.blueComponent)
  }
  func cg(_ alpha: CGFloat = 1) -> CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
  var color: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
  // Is it to be seen on a white page and on a black one?
  var stands: Bool { let high = max(red, green, blue), low = min(red, green, blue); return high > 0.45 && (high - low) / high > 0.35 && luminance < 0.80 }
  var luminance: CGFloat { 0.2126 * red + 0.7152 * green + 0.0722 * blue }
  // As light, for adding it up.
  var light: V3 { func one(_ c: CGFloat) -> Float { Float(c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)) }; return V3(one(red), one(green), one(blue)) }
}

// A coat of one figure: every colour it needs, designed together, or made from one of your own.
struct Palette: Equatable {
  let id: String, name: String
  let show: [Tint]                 // for the button: the main colour and what goes with it
  let mark: Tint                   // what Glide draws on the screen with: the main colour, or the collar of a black or white cat
  private(set) var coat: [SIMD4<Float>] // 14 colours and 6 lines of numbers, as the shaders count them
  static let colors = 14

  init(_ id: String, _ name: String, show: Int = 1, _ all: [Int: String], _ amounts: [SIMD4<Float>] = []) {
    self.id = id
    self.name = name
    coat = Array(repeating: SIMD4(0, 0, 0, 0), count: 20)
    for (index, hex) in all { coat[index] = SIMD4(Tint(hex: hex)!.light, 1) }
    for (index, line) in amounts.enumerated() { coat[Palette.colors + index] = line }
    self.show = [Tint(hex: all[0]!)!, Tint(hex: all[show] ?? all[0]!)!]
    mark = id.isEmpty ? self.show[0] : [0, 8, 7, 2].compactMap { all[$0].flatMap { Tint(hex: $0) } }.first(where: \.stands) ?? self.show[0]
  }
  func light(_ index: Int) -> V3 { V3(coat[index].x, coat[index].y, coat[index].z) }
  mutating func set(_ line: Int, _ value: SIMD4<Float>) { coat[Palette.colors + line] = value }
  func amount(_ line: Int) -> SIMD4<Float> { coat[Palette.colors + line] }

  func wearing(_ other: Palette) -> Palette { var out = self; out.coat = other.coat; return out }

  // The arrow in somebody's hand has the colour of what they wear.
  func lent(_ to: Palette) -> Palette { var out = self; let c = to.light(8), dim = max(c.x, max(c.y, c.z)) < 0.03; out.coat[0] = SIMD4(dim ? c + 0.05 : c, 1); out.coat[1] = SIMD4(c * 0.30, 1); out.coat[2] = SIMD4(c * 0.4 + V3(0.6, 0.6, 0.6), 1); out.coat[3] = SIMD4(0.95, 0.94, 0.92, 1); return out }

  static func all(_ shape: Shape) -> [Palette] {
    #if LOOKS
    if let theirs = looks(shape) { return theirs }
    #endif
    return jewels
  }
  static func has(_ shape: Shape, _ id: String) -> Bool { all(shape).contains { $0.id == id } }
  static func of(_ shape: Shape, _ id: String, _ tint: Tint) -> Palette { let all = all(shape); return all.first { $0.id == id } ?? (all.count == 1 ? all[0] : own(shape, tint)) }
  static func own(_ shape: Shape, _ tint: Tint) -> Palette {
    let white = Tint(1, 1, 1)
    #if LOOKS
    if let theirs = look(shape, tint) { return theirs }
    #endif
    let light = tint.luminance > 0.62
    return Palette("", "Your colour", [0: tint.hex, 1: tint.darker(0.52).hex, 2: tint.mixed(white, 0.62).hex, 3: light ? "2A2C31" : "FBF8F4"], [SIMD4(0.35, 1, light ? 0.5 : 0, 0.10)])
  }

}

// ── A figure that stands still ───────────────────────────────────────────

struct Pose: Equatable {}

// One picture of a figure in a layer, for the notch and for buttons: it costs nothing
// once it is made. Drawn in a square of 44 points, counted from the upper left.
final class Figure {
  let root = CALayer(), shape: Shape
  var tint = Tint(1, 1, 1), look: Palette?
  private var shown: Palette?, close = false
  init(_ shape: Shape) {
    self.shape = shape
    root.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
    root.contentsScale = 4
    root.contentsGravity = .resizeAspect
    root.minificationFilter = .trilinear
    root.actions = ["contents": NSNull()]
  }
  func quiet() { close = true } // for the notch: small, and on black
  var middle: CGPoint { CGPoint(x: 22, y: 22) }
  func set(_ pose: Pose) {
    let mine = Settings.look(shape), now = look ?? (mine.mark == tint ? mine : Palette.own(shape, tint))
    guard shown != now else { return }
    shown = now
    if shape == .cat { // its squares are whole pixels of the screen, so it is never made smaller or larger
      root.contentsGravity = .center; root.contentsScale = 2; root.minificationFilter = .nearest; root.magnificationFilter = .nearest
      root.contents = Portrait.of(shape, now, size: close ? 22 : 44, scale: 2, close: close)
      return
    }
    root.contents = Portrait.of(shape, now, size: close ? 22 : 44, scale: 4, close: close)
  }
}

// Pictures of figures, kept, because the same few are asked for again and again.
enum Portrait {
  private static let kept: NSCache<NSString, CGImage> = { let cache = NSCache<NSString, CGImage>(); cache.countLimit = 40; return cache }()
  static func of(_ shape: Shape, _ look: Palette, size: CGFloat, scale: CGFloat, close: Bool = false) -> CGImage? {
    let name = "\(shape.rawValue) \(look.id) \(look.show[0].hex) \(size) \(scale) \(close)" as NSString
    if let made = kept.object(forKey: name) { return made }
    if let still = still(shape, head: close) { kept.setObject(still, forKey: name); return still }
    guard let gpu = Gpu.shared() else { return nil }
    let who = shape.performer()
    who.dice = Dice(11)
    var sight = Sight(size: CGSize(width: size, height: size), scale: scale, unit: 1, middle: V2())
    if close { who.closeup(&sight) } else { who.frame(&sight) }
    var cue = Cue()
    cue.unit = sight.unit
    cue.look = V2(-14, 8)
    who.settle(cue, 1.4)
    guard let image = Canvas(gpu).image(sight, 0, { who.paint($0, look) }) else { return nil }
    kept.setObject(image, forKey: name)
    return image
  }
  // The drawn ones bring small pictures along, so that nobody has to open all their poses for a button.
  private static func still(_ shape: Shape, head: Bool) -> CGImage? {
    guard !shape.plain, let source = CGImageSourceCreateWithURL(FigureModel.folder.appendingPathComponent(shape.rawValue + (head ? "-head.webp" : "-still.webp")) as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
  }
}
