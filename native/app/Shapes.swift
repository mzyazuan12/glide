// What Glide's pointer looks like: the arrow, an orb, a cat, a bird and a fish.
//
// Each is a handful of layers that follow a few numbers (`Pose`), so nothing moves
// by itself: whoever holds a figure sets a new pose for as long as there is
// something to see. All of them are drawn in a square of 44 points, counted from
// the upper left, and look to the left, where the mouse is.

import AppKit

struct Pose: Equatable {
  var phase: CGFloat = 0    // of a step, a wing beat or a stroke of the tail; 1 is one round
  var pace: CGFloat = 0     // 0 stands still, 1 is as fast as it can
  var face: CGFloat = 1     // 1 looks left, -1 right, in between it turns
  var lean: CGFloat = 0     // radians, with the way it moves
  var blink: CGFloat = 0    // 1: eyes closed
  var breath: CGFloat = 0   // 0 to 1 and back
  var think: CGFloat = 0    // how much it is thinking, 0 to 1, and
  var beat: CGFloat = 0     // where in that it is
  var listen: CGFloat = 0
  var level: CGFloat = 0    // how loud the voice is
  var point: CGFloat = 0    // 1: it works, and its tip has to be exact
  var press: CGFloat = 0    // 1: squeezed by a click
}

enum Shape: String, CaseIterable {
  case arrow, orb, cat, bird, fish
  var name: String { ["arrow": "Arrow", "orb": "Orb", "cat": "Cat", "bird": "Bird", "fish": "Fish"][rawValue]! }
  func make() -> Figure {
    switch self {
    case .arrow: return Arrow()
    case .orb: return Orb()
    case .cat: return Cat()
    case .bird: return Bird()
    case .fish: return Fish()
    }
  }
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
  // Chosen to stand out from each other, and with the dark rim from any page.
  static let presets: [(name: String, hex: String)] = [
    ("Yellow", "FFD60A"), ("Orange", "FF8A1F"), ("Coral", "FF5A52"), ("Pink", "FF6FB5"),
    ("Violet", "A07BFF"), ("Blue", "3D9BFF"), ("Mint", "2FD6A3"), ("White", "F4F5F7"),
  ]
  func mixed(_ other: Tint, _ part: CGFloat) -> Tint { Tint(red + (other.red - red) * part, green + (other.green - green) * part, blue + (other.blue - blue) * part) }
  var light: Tint { mixed(Tint(1, 1, 1), 0.42) }
  var pale: Tint { mixed(Tint(1, 1, 1), 0.78) }
  var shade: Tint { darker(0.86) }
  var deep: Tint { darker(0.62) }
  // In shadow a colour does not only get darker: yellow turns to orange, green to blue, blue to violet.
  private func darker(_ part: CGFloat) -> Tint {
    var hue: CGFloat = 0, full: CGFloat = 0, bright: CGFloat = 0, clear: CGFloat = 0
    color.getHue(&hue, saturation: &full, brightness: &bright, alpha: &clear)
    guard full > 0.12 else { return Tint(red * part * 0.97, green * part * 0.98, blue * part * 1.02) }
    let turn: CGFloat = (0.06..<0.25).contains(hue) ? -0.05 : (0.25..<0.72).contains(hue) ? 0.03 : -0.02
    let made = NSColor(hue: (hue + turn * (1 - part) / 0.2 + 1).truncatingRemainder(dividingBy: 1), saturation: min(1, full * 1.06), brightness: bright * part, alpha: 1).usingColorSpace(.sRGB)!
    return Tint(made.redComponent, made.greenComponent, made.blueComponent)
  }
  func cg(_ alpha: CGFloat = 1) -> CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
  var color: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
  var luminance: CGFloat { 0.2126 * red + 0.7152 * green + 0.0722 * blue }
}

private let ink = CGColor(srgbRed: 0.055, green: 0.05, blue: 0.07, alpha: 1)
private let paper = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

// ── Drawing ──────────────────────────────────────────────────────────────

// "M1,2 L3,4 C1,2 3,4 5,6 Q1,2 3,4 Z", capital letters only.
func drawn(_ text: String) -> CGPath {
  let path = CGMutablePath()
  var numbers: [CGFloat] = [], op: Character = "M"
  func flush() {
    func at(_ index: Int) -> CGPoint { CGPoint(x: numbers[index], y: numbers[index + 1]) }
    switch op {
    case "M" where numbers.count >= 2: path.move(to: at(0))
    case "L": for index in stride(from: 0, to: numbers.count - 1, by: 2) { path.addLine(to: at(index)) }
    case "C": for index in stride(from: 0, to: numbers.count - 5, by: 6) { path.addCurve(to: at(index + 4), control1: at(index), control2: at(index + 2)) }
    case "Q": for index in stride(from: 0, to: numbers.count - 3, by: 4) { path.addQuadCurve(to: at(index + 2), control: at(index)) }
    case "Z": path.closeSubpath()
    default: break
    }
    numbers = []
  }
  var number = ""
  func take() { if let value = Double(number) { numbers.append(CGFloat(value)) }; number = "" }
  for sign in text {
    if sign.isLetter { take(); flush(); op = sign } else if sign == " " || sign == "," { take() } else { number.append(sign) }
  }
  take()
  flush()
  return path
}
private func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil) }

// One piece of a figure. It exists twice: its rim lies under all other pieces, so
// that the whole has one clean outline, and its face lies on top.
final class Piece {
  let face = CAShapeLayer()
  private let line = CAShapeLayer(), rim = CAShapeLayer()
  private let thick: Bool
  init(_ path: CGPath, pivot: CGPoint, in figure: Figure, stroke: CGFloat = 0) {
    thick = stroke > 0
    for layer in [line, rim, face] {
      layer.path = path
      layer.lineJoin = .round
      layer.lineCap = .round
      layer.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
      layer.anchorPoint = CGPoint(x: pivot.x / 44, y: pivot.y / 44)
      layer.position = pivot
      layer.fillColor = nil
    }
    line.strokeColor = paper
    line.lineWidth = stroke + 2 * (Figure.rim + Figure.line)
    rim.strokeColor = ink
    rim.lineWidth = stroke + 2 * Figure.rim
    if thick { face.lineWidth = stroke } else { line.fillColor = paper; rim.fillColor = ink }
    figure.lines.addSublayer(line)
    figure.rims.addSublayer(rim)
    figure.faces.addSublayer(face)
  }
  // A piece is either an area or a thick line.
  func color(_ color: CGColor) { if thick { face.strokeColor = color } else { face.fillColor = color } }
  func set(turn: CGFloat = 0, move: CGPoint = .zero, wide: CGFloat = 1, tall: CGFloat = 1, shown: CGFloat = 1) {
    var way = CATransform3DMakeTranslation(move.x, move.y, 0)
    way = CATransform3DRotate(way, turn, 0, 0, 1)
    way = CATransform3DScale(way, wide, tall, 1)
    for layer in [line, rim, face] { layer.transform = way; layer.opacity = Float(shown) }
  }
  func path(_ path: CGPath) { for layer in [line, rim, face] { layer.path = path } }
}

class Figure {
  static let rim: CGFloat = 1.15, line: CGFloat = 1.25
  let root = CALayer()
  fileprivate let body = CALayer(), lines = CALayer(), rims = CALayer(), faces = CALayer()
  let halo = CAGradientLayer()
  private let tip = CALayer(), tipFace = CAShapeLayer()
  var tint = Tint(hex: "FFD60A")! { didSet { paint() } }
  // The exact point, and what has to stay on the screen around it, from the upper left of the square.
  var hot: CGPoint { CGPoint(x: 5, y: 5) }
  var reach: CGSize { CGSize(width: 36, height: 36) }
  fileprivate var carries: Bool { true } // a small arrow of its own while it works

  init() {
    root.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
    root.isGeometryFlipped = true
    halo.type = .radial
    halo.frame = CGRect(x: -14, y: -14, width: 72, height: 72)
    halo.startPoint = CGPoint(x: 0.5, y: 0.5)
    halo.endPoint = CGPoint(x: 1, y: 1)
    halo.opacity = 0
    root.addSublayer(halo)
    body.bounds = root.bounds
    body.position = CGPoint(x: 22, y: 22)
    root.addSublayer(body)
    for layer in [lines, rims, faces] { layer.frame = root.bounds; body.addSublayer(layer) }
    body.shadowOpacity = 0.28
    body.shadowRadius = 2.2
    body.shadowOffset = CGSize(width: 0, height: 1.6)
    if carries {
      tip.bounds = root.bounds
      tip.anchorPoint = CGPoint(x: hot.x / 44, y: hot.y / 44)
      tip.position = hot
      let path = Arrow.path(0.74, tip: hot)
      for (width, color) in [(2 * (Figure.rim + Figure.line), paper), (2 * Figure.rim, ink), (0, nil)] as [(CGFloat, CGColor?)] {
        let layer = color == nil ? tipFace : CAShapeLayer()
        layer.path = path
        layer.lineJoin = .round
        layer.strokeColor = color
        layer.fillColor = color
        layer.lineWidth = width
        tip.addSublayer(layer)
      }
      tip.opacity = 0
      root.addSublayer(tip)
    }
  }

  // On black it needs neither its white line nor a shadow.
  func quiet() { lines.isHidden = true; rims.isHidden = true; body.shadowOpacity = 0 }
  // The middle of what is drawn, for places where it stands alone.
  var middle: CGPoint { CGPoint(x: 23, y: 22) }

  func paint() {
    halo.colors = [tint.cg(0.75), tint.cg(0.28), tint.cg(0)]
    halo.locations = [0, 0.4, 0.72]
    tipFace.fillColor = tint.cg()
  }

  func set(_ pose: Pose) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let scale = 1 - 0.16 * pose.press
    var way = CATransform3DIdentity
    if carries {
      // While it works the figure makes room for its arrow and follows close behind.
      way = CATransform3DTranslate(way, 8 * pose.point, 9 * pose.point, 0)
      way = CATransform3DScale(way, 1 - 0.14 * pose.point, 1 - 0.14 * pose.point, 1)
      tip.opacity = Float(pose.point)
      tip.transform = CATransform3DMakeScale((0.6 + 0.4 * pose.point) * scale, (0.6 + 0.4 * pose.point) * scale, 1)
    }
    let turned = pose.face < 0 ? min(-0.12, pose.face) : max(0.12, pose.face) // never as thin as paper
    way = CATransform3DScale(way, turned * (carries ? 1 : scale), carries ? 1 : scale, 1)
    body.transform = way
    halo.opacity = Float(pose.listen * (0.35 + 0.65 * pose.level))
    let wide = 0.72 + 0.4 * pose.level
    halo.transform = CATransform3DMakeScale(wide, wide, 1)
    move(pose)
    CATransaction.commit()
  }
  fileprivate func move(_ pose: Pose) {}
  fileprivate func wave(_ phase: CGFloat, _ late: CGFloat = 0) -> CGFloat { sin((phase - late) * 2 * .pi) }
}

// An eye that can close and look somewhere.
private final class Eye {
  private let ball = CAShapeLayer(), shine = CAShapeLayer(), lid = CAShapeLayer()
  private let at: CGPoint, size: CGFloat
  init(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, in parent: CALayer) {
    at = CGPoint(x: x, y: y)
    self.size = size
    ball.path = CGPath(ellipseIn: CGRect(x: -size, y: -size * 1.12, width: 2 * size, height: 2.24 * size), transform: nil)
    ball.fillColor = ink
    shine.path = circle(-size * 0.3, -size * 0.42, size * 0.38)
    shine.fillColor = paper
    let arc = CGMutablePath()
    arc.move(to: CGPoint(x: -size, y: -size * 0.1))
    arc.addQuadCurve(to: CGPoint(x: size, y: -size * 0.1), control: CGPoint(x: 0, y: size * 0.9))
    lid.path = arc
    lid.fillColor = nil
    lid.strokeColor = ink
    lid.lineWidth = max(1.1, size * 0.5)
    lid.lineCap = .round
    for layer in [ball, shine, lid] { layer.position = at; parent.addSublayer(layer) }
  }
  func set(_ closed: CGFloat, look: CGPoint = .zero) {
    let open = max(0.05, 1 - closed)
    for layer in [ball, shine] { layer.position = CGPoint(x: at.x + look.x, y: at.y + look.y); layer.transform = CATransform3DMakeScale(1, open, 1); layer.opacity = closed > 0.82 ? 0 : 1 }
    lid.opacity = closed > 0.82 ? 1 : 0
  }
}

// ── The arrow ────────────────────────────────────────────────────────────

// The same pointer the helper draws (native/livedesk.m): from outside in a white
// line, a black rim and the coloured face, so one of them stands out anywhere.
final class Arrow: Figure {
  static func path(_ scale: CGFloat, tip: CGPoint) -> CGPath {
    let path = CGMutablePath()
    for (index, point) in [(0.0, 0.0), (4.7, 16.4), (8.4, 10.6), (15.4, 9.6)].enumerated() {
      let at = CGPoint(x: tip.x + point.0 * scale, y: tip.y + point.1 * scale)
      if index == 0 { path.move(to: at) } else { path.addLine(to: at) }
    }
    path.closeSubpath()
    return path
  }
  private let color = CAGradientLayer(), shape = CAShapeLayer()
  override var hot: CGPoint { CGPoint(x: 5, y: 5) }
  override var reach: CGSize { CGSize(width: 25, height: 27) }
  override var middle: CGPoint { CGPoint(x: 14, y: 15.5) }
  override fileprivate var carries: Bool { false }
  override init() {
    super.init()
    body.anchorPoint = CGPoint(x: hot.x / 44, y: hot.y / 44)
    body.position = hot
    let path = Arrow.path(1.36, tip: hot)
    for (parent, width, tone) in [(lines, 6.0, paper), (rims, 3.4, ink)] {
      let layer = CAShapeLayer()
      layer.path = path
      layer.lineJoin = .round
      layer.lineWidth = width
      layer.strokeColor = tone
      layer.fillColor = tone
      parent.addSublayer(layer)
    }
    shape.path = path
    shape.lineJoin = .round
    shape.lineWidth = 0.6
    shape.strokeColor = ink
    shape.fillColor = ink
    color.frame = root.bounds
    color.startPoint = CGPoint(x: 0.12, y: 0.1)
    color.endPoint = CGPoint(x: 0.52, y: 0.6)
    color.mask = shape
    faces.addSublayer(color)
    halo.position = CGPoint(x: 11, y: 12)
    paint()
  }
  override func paint() { super.paint(); color.colors = [tint.light.cg(), tint.cg(), tint.mixed(tint.shade, 0.5).cg()]; color.locations = [0, 0.45, 1] }
  override fileprivate func move(_ pose: Pose) {
    // It sways a little while it thinks, and leans into the way it flies.
    let sway = 0.12 * sin(pose.beat * 2 * .pi) * pose.think
    body.transform = CATransform3DRotate(CATransform3DMakeScale(1 - 0.16 * pose.press, 1 - 0.16 * pose.press, 1), pose.lean + sway, 0, 0, 1)
  }
}

// ── The orb ──────────────────────────────────────────────────────────────

// A drop of light: glass outside, a slow glow inside.
final class Orb: Figure {
  private let ball = CAGradientLayer(), glow = CAGradientLayer(), gloss = CAGradientLayer(), foot = CAGradientLayer(), clip = CALayer(), ring = CAShapeLayer()
  override var reach: CGSize { CGSize(width: 30, height: 30) }
  override var middle: CGPoint { CGPoint(x: 17, y: 17) }
  private static let r: CGFloat = 11.2, at = CGPoint(x: 17, y: 17)
  override init() {
    super.init()
    let r = Orb.r, at = Orb.at
    let line = CAShapeLayer()
    line.path = circle(at.x, at.y, r + 2)
    line.fillColor = paper
    lines.addSublayer(line)
    ring.path = circle(at.x, at.y, r + 0.7)
    rims.addSublayer(ring)
    clip.frame = CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)
    clip.cornerRadius = r
    clip.masksToBounds = true
    faces.addSublayer(clip)
    ball.frame = clip.bounds
    ball.type = .radial
    ball.startPoint = CGPoint(x: 0.36, y: 0.28)
    ball.endPoint = CGPoint(x: 1.12, y: 1.06)
    foot.frame = CGRect(x: 1, y: r * 0.95, width: 2 * r - 2, height: r * 1.3)
    foot.type = .radial
    foot.startPoint = CGPoint(x: 0.5, y: 0.62)
    foot.endPoint = CGPoint(x: 1, y: 1.15)
    glow.frame = CGRect(x: 0, y: 0, width: 1.5 * r, height: 1.5 * r)
    glow.type = .radial
    glow.startPoint = CGPoint(x: 0.5, y: 0.5)
    glow.endPoint = CGPoint(x: 1, y: 1)
    gloss.frame = CGRect(x: r * 0.28, y: r * 0.1, width: r * 1.05, height: r * 0.86)
    gloss.type = .radial
    gloss.colors = [CGColor(gray: 1, alpha: 0.95), CGColor(gray: 1, alpha: 0.5), CGColor(gray: 1, alpha: 0)]
    gloss.locations = [0, 0.35, 1]
    gloss.startPoint = CGPoint(x: 0.5, y: 0.42)
    gloss.endPoint = CGPoint(x: 1, y: 0.95)
    [ball, foot, glow, gloss].forEach(clip.addSublayer)
    halo.position = at
    body.anchorPoint = CGPoint(x: at.x / 44, y: at.y / 44)
    body.position = at
    paint()
    set(Pose())
  }
  override func paint() {
    super.paint()
    ring.fillColor = tint.deep.mixed(Tint(0.05, 0.04, 0.08), 0.62).cg()
    ball.colors = [tint.light.cg(), tint.cg(), tint.shade.cg(), tint.deep.cg()]
    ball.locations = [0, 0.4, 0.74, 1]
    foot.colors = [tint.pale.cg(0.8), tint.light.cg(0)]
    glow.colors = [CGColor(gray: 1, alpha: 0.75), CGColor(gray: 1, alpha: 0)]
  }
  override fileprivate func move(_ pose: Pose) {
    let r = Orb.r, turn = pose.beat * 2 * .pi, away = r * 0.42 * pose.think
    glow.position = CGPoint(x: r + cos(turn) * away, y: r * 1.05 + sin(turn) * away)
    glow.opacity = Float(0.12 + 0.1 * pose.breath + 0.6 * pose.think + 0.5 * pose.listen * pose.level)
    // Fast, it is drawn out along its way like a drop.
    let stretch = 0.16 * pose.pace, swell = 1 + 0.035 * pose.breath + 0.12 * pose.listen * pose.level
    body.transform = CATransform3DScale(CATransform3DRotate(body.transform, pose.lean, 0, 0, 1), (1 + stretch) * swell, (1 - stretch * 0.7) * swell, 1)
  }
}

// ── The fish ─────────────────────────────────────────────────────────────

final class Fish: Figure {
  private var tail: Piece!, top: Piece!, trunk: Piece!, fin: Piece!
  private let clip = CALayer(), belly = CAShapeLayer(), bands = [CAShapeLayer(), CAShapeLayer()], bubbles = (0..<3).map { _ in CAShapeLayer() }, mouth = CAShapeLayer()
  private var eye: Eye!
  private static let trunk = "M5.2,21.6 C7.6,14.2 14.2,10 20.6,10 C27.6,10 32.6,14.6 35.4,20.4 C32.8,27.6 27.4,32.4 20.4,32.4 C13.4,32.4 7.4,28.8 5.2,21.6 Z"
  override var reach: CGSize { CGSize(width: 40, height: 32) }
  override init() {
    super.init()
    tail = Piece(drawn("M33.4,20.6 C36,17 38,12.6 41.6,11.4 C43.4,14.4 42,18.4 41.2,20.8 C42,23.6 43.4,27.6 41.4,30.4 C37.8,29 36,24.2 33.4,20.6 Z"), pivot: CGPoint(x: 34, y: 20.6), in: self)
    top = Piece(drawn("M15,11.6 C16.6,6.8 22.4,4.4 27.6,5.6 C27,8.6 28,11.6 30,14.4 C25,12.6 20,11.4 15,11.6 Z"), pivot: CGPoint(x: 23, y: 12), in: self)
    trunk = Piece(drawn(Fish.trunk), pivot: CGPoint(x: 20, y: 21), in: self)
    let shape = CAShapeLayer()
    shape.path = drawn(Fish.trunk)
    clip.frame = root.bounds
    clip.mask = shape
    trunk.face.addSublayer(clip)
    belly.path = drawn("M2,25 C10,30 22,30.6 36,23 L36,36 L2,36 Z")
    clip.addSublayer(belly)
    bands[0].path = drawn("M15.4,8 C12.6,15 12.6,27 15.6,35 L20,35 C17,27 17.2,15 20,8 Z")
    bands[1].path = drawn("M27.4,8 C25.6,16 25.8,26 27.8,35 L31,35 C29.2,26 29,16 30.4,8 Z")
    for band in bands { band.fillColor = CGColor(gray: 1, alpha: 0.95); clip.addSublayer(band) }
    mouth.path = drawn("M6.6,24.6 Q8.4,25.8 10,24.6")
    mouth.strokeColor = ink
    mouth.fillColor = nil
    mouth.lineWidth = 1.1
    mouth.lineCap = .round
    trunk.face.addSublayer(mouth)
    eye = Eye(11.2, 18.8, 2.35, in: trunk.face)
    fin = Piece(drawn("M21.4,22.6 C25,21.6 28.4,23.4 29,26.8 C25.8,28.4 22.2,27.4 20.8,25 C20.2,24 20.6,23 21.4,22.6 Z"), pivot: CGPoint(x: 21.4, y: 24), in: self)
    for bubble in bubbles { bubble.fillColor = CGColor(gray: 1, alpha: 0.85); bubble.strokeColor = ink; bubble.lineWidth = 0.9; bubble.path = circle(0, 0, 1.9); bubble.opacity = 0; root.addSublayer(bubble) }
    paint()
    set(Pose())
  }
  override func paint() {
    super.paint()
    guard fin != nil else { return }
    trunk.color(tint.cg())
    tail.color(tint.shade.cg())
    top.color(tint.shade.cg())
    fin.color(tint.shade.cg())
    belly.fillColor = tint.light.cg()
  }
  override fileprivate func move(_ pose: Pose) {
    let swim = 0.12 + 0.88 * pose.pace, stroke = wave(pose.phase), late = wave(pose.phase, 0.18)
    // Seen from the side a tail beats towards you: it gets shorter and longer, and bends a little.
    tail.set(turn: late * 0.16 * swim, wide: 1 - 0.42 * swim * (0.5 + 0.5 * stroke), tall: 1 + 0.05 * stroke * swim)
    top.set(turn: late * 0.05 * swim + 0.08 * pose.listen, tall: 1 - 0.18 * pose.pace + 0.14 * pose.listen)
    fin.set(turn: 0.12 + 0.4 * wave(pose.phase, 0.3) * swim + 0.22 * pose.breath)
    trunk.set(turn: stroke * 0.03 * swim, tall: 1 + 0.02 * pose.breath)
    eye.set(pose.blink, look: CGPoint(x: -0.5 * pose.think, y: -0.8 * pose.think))
    body.transform = CATransform3DTranslate(CATransform3DRotate(body.transform, 0.2 - 0.14 * pose.pace + pose.lean * 0.7 - 0.05 * pose.listen, 0, 0, 1), 0, -0.8 * pose.breath, 0)
    for (index, bubble) in bubbles.enumerated() {
      let part = (pose.beat * 1.4 + CGFloat(index) / 3).truncatingRemainder(dividingBy: 1)
      bubble.position = CGPoint(x: 5 - 1.5 * sin(part * 7 + CGFloat(index)), y: 14 - 16 * part)
      bubble.opacity = Float(pose.think * (1 - pose.point) * sin(part * .pi))
      bubble.transform = CATransform3DMakeScale(0.55 + 0.6 * part, 0.55 + 0.6 * part, 1)
    }
  }
}

// ── The bird ─────────────────────────────────────────────────────────────

final class Bird: Figure {
  private var tail: Piece!, trunk: Piece!, beak: Piece!, under: Piece!, wing: Piece!, feet: [Piece] = []
  private let clip = CALayer(), chest = CAShapeLayer(), cheek = CAShapeLayer(), feathers = CAShapeLayer(), notes = (0..<2).map { _ in CAShapeLayer() }
  private var eye: Eye!
  private static let trunk = "M8,19.6 C8,12.6 13,8 19.2,8 C25.4,8 29.2,11.8 31,16.6 C33,21.6 34.6,23.4 36.4,25.4 C34.4,31.8 28.4,35.2 21.6,35.2 C13.4,35.2 8,29.4 8,19.6 Z"
  override var reach: CGSize { CGSize(width: 39, height: 36) }
  override init() {
    super.init()
    for x in [18.5, 23.5] as [CGFloat] { feet.append(Piece(drawn("M\(x),34 L\(x),38.6"), pivot: CGPoint(x: x, y: 33), in: self, stroke: 1.7)) }
    tail = Piece(drawn("M31.6,23.6 C35.6,22.6 39.6,20.6 42.2,18.4 C43.6,22.6 41.6,28.2 36.4,30.6 C34,31.6 31.8,29.4 31,27.4 Z"), pivot: CGPoint(x: 32, y: 27), in: self)
    under = Piece(drawn("M19,19.6 C25,16.4 33.6,18 38.2,25.4 C32,30.4 22.6,30.6 18.4,25.6 C16.8,23.6 17,20.8 19,19.6 Z"), pivot: CGPoint(x: 20, y: 21), in: self)
    beak = Piece(drawn("M9.4,16.6 L2.8,20 C2.4,20.3 2.4,20.8 2.9,21 L9.4,23 Z"), pivot: CGPoint(x: 9, y: 20), in: self)
    trunk = Piece(drawn(Bird.trunk), pivot: CGPoint(x: 21, y: 34), in: self)
    let shape = CAShapeLayer()
    shape.path = drawn(Bird.trunk)
    clip.frame = root.bounds
    clip.mask = shape
    trunk.face.addSublayer(clip)
    chest.path = drawn("M6,22 C11,20.6 17,24 18.6,29.6 C19.4,32.4 21.6,34.6 25,37 L6,37 Z")
    cheek.path = circle(14.6, 22.2, 1.9)
    clip.addSublayer(chest)
    clip.addSublayer(cheek)
    eye = Eye(14.4, 17, 2.3, in: trunk.face)
    wing = Piece(drawn("M19,19.6 C25,16.4 33.6,18 38.2,25.4 C32,30.4 22.6,30.6 18.4,25.6 C16.8,23.6 17,20.8 19,19.6 Z"), pivot: CGPoint(x: 20, y: 21.4), in: self)
    feathers.path = drawn("M25.4,26.6 Q29.4,26.6 32.4,24.8 M23.4,23.4 Q27.4,23.6 30.6,22")
    feathers.fillColor = nil
    feathers.lineWidth = 1.1
    feathers.lineCap = .round
    wing.face.addSublayer(feathers)
    paint()
    set(Pose())
  }
  override func paint() {
    super.paint()
    guard wing != nil else { return }
    let warm = tint.red > 0.85 && tint.green > 0.4 && tint.blue < 0.4 // a yellow bird with a yellow beak has none
    let bill = warm ? Tint(hex: "FF6B2C")! : Tint(hex: "FFB02E")!
    trunk.color(tint.cg())
    tail.color(tint.shade.cg())
    under.color(tint.deep.cg())
    wing.color(tint.shade.cg())
    beak.color(bill.cg())
    feet.forEach { $0.color(bill.cg()) }
    chest.fillColor = tint.pale.cg()
    cheek.fillColor = Tint(hex: "FF7A8A")!.cg(0.55)
    feathers.strokeColor = tint.deep.cg(0.8)
  }
  override fileprivate func move(_ pose: Pose) {
    let fly = min(1, pose.pace * 1.6), flap = wave(pose.phase), sit = 1 - fly
    wing.set(turn: -fly * (0.55 + 0.95 * flap) - 0.05 * pose.breath, wide: 1, tall: 1 - 0.18 * fly * flap)
    under.set(turn: -fly * (0.42 + 0.95 * flap), wide: 0.94, tall: 0.9, shown: fly > 0.05 ? 1 : 0)
    tail.set(turn: 0.12 * fly * wave(pose.phase, 0.25) - 0.1 * pose.listen + 0.12 * pose.think * sin(pose.beat * 4 * .pi))
    for (index, foot) in feet.enumerated() { foot.set(turn: 0.9 * fly, move: CGPoint(x: 0, y: -3.4 * fly), shown: 1); _ = index }
    trunk.set(wide: 1 - 0.012 * pose.breath, tall: 1 + 0.028 * pose.breath * sit)
    beak.set(move: CGPoint(x: 0, y: -0.7 * pose.breath * sit), tall: 1 + 0.0 * pose.level)
    eye.set(pose.blink, look: CGPoint(x: -0.3 * pose.think, y: -0.9 * pose.think))
    // It holds its head to one side to listen, and hops up a little with every beat of the wings.
    let tilt = 0.1 * fly + pose.lean * 0.8 + 0.2 * pose.listen + 0.12 * pose.think * sin(pose.beat * 2 * .pi)
    body.transform = CATransform3DTranslate(CATransform3DRotate(body.transform, tilt, 0, 0, 1), 0, fly * 1.8 * flap, 0)
  }
}

// ── The cat ──────────────────────────────────────────────────────────────

// It lies down like a loaf when there is nothing to do, and runs when you do.
final class Cat: Figure {
  private var tail: Piece!, legs: [Piece] = [], trunk: Piece!, ears: [Piece] = [], head: Piece!
  private let stripes = CAShapeLayer(), marks = CAShapeLayer(), muzzle = CAShapeLayer(), nose = CAShapeLayer(), mouth = CAShapeLayer(), inner = [CAShapeLayer(), CAShapeLayer()], clip = CALayer()
  private let chin = CAShapeLayer()
  private var eyes: [Eye] = []
  override var reach: CGSize { CGSize(width: 40, height: 37) }
  private static let trunk = "M13,25 C15,20.6 21,19.4 27,19.8 C34,20.2 38.6,24 38.8,30 C39,35 36.4,37.4 32,37.4 L16,37.4 C12,37.4 10.4,34.6 10.6,31.4 C10.8,28.8 11.8,27 13,25 Z"
  override init() {
    super.init()
    tail = Piece(Cat.tail(0, 0), pivot: CGPoint(x: 36, y: 31), in: self, stroke: 4)
    for x in [19, 34, 15.5, 30.5] as [CGFloat] { legs.append(Piece(drawn("M\(x),32 L\(x),37.4"), pivot: CGPoint(x: x, y: 31), in: self, stroke: 4)) }
    trunk = Piece(drawn(Cat.trunk), pivot: CGPoint(x: 25, y: 37), in: self)
    stripes.path = drawn("M27.4,20.4 L26.6,24.4 M31.6,21.4 L30.4,25.4 M35.4,23.8 L33.8,27.2")
    stripes.fillColor = nil
    stripes.lineWidth = 2
    stripes.lineCap = .round
    let shape = CAShapeLayer()
    shape.path = drawn(Cat.trunk)
    clip.frame = root.bounds
    clip.mask = shape
    clip.addSublayer(stripes)
    trunk.face.addSublayer(clip)
    ears = [Piece(drawn("M5.6,16 L5.4,7.4 C5.4,6.4 6.4,6 7.2,6.6 L13.4,11.4 Z"), pivot: CGPoint(x: 9, y: 13), in: self),
            Piece(drawn("M16.4,11.2 L22.4,6.4 C23.2,5.8 24.2,6.2 24.2,7.2 L24.2,16 Z"), pivot: CGPoint(x: 20.6, y: 13), in: self)]
    for (index, path) in ["M7.4,13 L7.3,9.6 L10.4,12 Z", "M19.4,11.8 L22.3,9.5 L22.3,13 Z"].enumerated() { inner[index].path = drawn(path); inner[index].lineJoin = .round; inner[index].lineWidth = 1; ears[index].face.addSublayer(inner[index]) }
    head = Piece(drawn("M4.2,19.8 C4.2,13.4 8.6,10.2 14.8,10.2 C21,10.2 25.4,13.4 25.4,19.8 C25.4,26 20.8,29 14.8,29 C8.8,29 4.2,26 4.2,19.8 Z"), pivot: CGPoint(x: 16, y: 25), in: self)
    marks.path = drawn("M14.8,10.8 L14.8,13.8 M11.4,11.4 L11.9,13.4 M18.2,11.4 L17.7,13.4")
    marks.fillColor = nil
    marks.lineWidth = 1.5
    marks.lineCap = .round
    muzzle.path = drawn("M14.8,20.6 C18.6,20.6 20.6,22.6 20,25 C19.4,27.2 17.4,28.2 14.8,28.2 C12.2,28.2 10.2,27.2 9.6,25 C9,22.6 11,20.6 14.8,20.6 Z")
    nose.path = drawn("M13.6,21.9 L16,21.9 C16.4,21.9 16.5,22.3 16.3,22.6 L15.2,23.7 C15,23.9 14.6,23.9 14.4,23.7 L13.3,22.6 C13.1,22.3 13.2,21.9 13.6,21.9 Z")
    mouth.path = drawn("M12.6,25 Q13.8,26.2 14.8,24.6 Q15.8,26.2 17,25")
    mouth.fillColor = nil
    mouth.strokeColor = ink
    mouth.lineWidth = 0.9
    mouth.lineCap = .round
    nose.fillColor = ink
    [marks, muzzle, nose, mouth].forEach(head.face.addSublayer)
    eyes = [Eye(9.8, 19.4, 2.15, in: head.face), Eye(19.8, 19.4, 2.15, in: head.face)]
    chin.path = drawn("M25.3,18.6 C25.8,25.8 21,28.9 15.6,28.9")
    chin.fillColor = nil
    chin.lineWidth = 1.1
    chin.lineCap = .round
    head.face.addSublayer(chin)
    paint()
    set(Pose())
  }
  // From the back it hangs in a soft bow, or stands up.
  private static func tail(_ up: CGFloat, _ swing: CGFloat) -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 35, y: 32))
    let end = CGPoint(x: 39.5 + swing * 2.4 - 0.5 * up, y: 19 - 7 * up)
    path.addCurve(to: end, control1: CGPoint(x: 41.4, y: 31.6), control2: CGPoint(x: 42 - swing * 3, y: 25 - 4 * up))
    return path
  }
  override func paint() {
    super.paint()
    guard head != nil else { return }
    let mark = tint.mixed(tint.deep, 0.62).cg()
    trunk.color(tint.cg())
    head.color(tint.cg())
    chin.strokeColor = tint.deep.cg(0.85)
    tail.color(tint.shade.cg())
    ears.forEach { $0.color(tint.cg()) }
    inner.forEach { $0.fillColor = Tint(hex: "FF9DA8")!.cg(); $0.strokeColor = Tint(hex: "FF9DA8")!.cg() }
    for (index, leg) in legs.enumerated() { leg.color(index < 2 ? tint.shade.cg() : tint.light.cg()) }
    stripes.strokeColor = mark
    marks.strokeColor = mark
    muzzle.fillColor = tint.pale.cg()
  }
  override fileprivate func move(_ pose: Pose) {
    let run = min(1, pose.pace * 1.7), up = max(run * 0.5, max(pose.listen, pose.think * 0.75))
    let swing = run * wave(pose.phase, 0.3) + (1 - run) * (pose.breath - 0.5) * 0.5 + pose.think * sin(pose.beat * 4 * .pi)
    tail.path(Cat.tail(up, swing))
    // A gallop: the hind legs a good moment after the front ones, each pair almost together.
    for (index, leg) in legs.enumerated() {
      let front = index == 0 || index == 2, late: CGFloat = (front ? 0 : 0.42) + (index < 2 ? 0.1 : 0)
      leg.set(turn: run * 0.95 * wave(pose.phase, late), move: CGPoint(x: 0, y: run * 2.4), tall: 1, shown: run > 0.04 ? 1 : 0)
    }
    let bound = run * wave(pose.phase, 0.12)
    trunk.set(turn: bound * 0.07, move: CGPoint(x: 0, y: -2.6 * run - bound), wide: 1 + 0.05 * bound, tall: 1 - 0.1 * run + 0.03 * pose.breath * (1 - run))
    let nod = -0.05 * pose.think - 0.1 * pose.listen + 0.05 * bound, drop = CGPoint(x: -1.4 * run, y: -1.2 * run - bound * 1.2 - 0.8 * pose.breath * (1 - run) - 1.2 * pose.listen)
    head.set(turn: nod, move: drop)
    for (index, ear) in ears.enumerated() {
      let side: CGFloat = index == 0 ? -1 : 1
      ear.set(turn: nod - side * 0.12 * pose.listen + side * 0.24 * run, move: drop, tall: 1 + 0.14 * pose.listen - 0.12 * run)
    }
    eyes.forEach { $0.set(pose.blink, look: CGPoint(x: -0.5 * pose.think, y: -0.9 * pose.think)) }
    body.transform = CATransform3DRotate(body.transform, pose.lean * 0.4, 0, 0, 1)
  }
}
