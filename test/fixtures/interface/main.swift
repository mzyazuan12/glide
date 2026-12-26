import Foundation
import simd

func near(_ a: CGFloat, _ b: CGFloat, _ by: CGFloat = 0.01) -> Bool { abs(a - b) <= by }

// ── The notch ────────────────────────────────────────────────────────────

// On every display it begins at the top pixel, in every size, also when the menu bar
// hides, and at rest it is exactly as high as the camera housing.
for origin in [CGPoint.zero, CGPoint(x: -1728, y: 910), CGPoint(x: 700, y: -1117)] {
  let display = CGRect(origin: origin, size: CGSize(width: 1728, height: 1117))
  for top: CGFloat in [0, 24, 33, 38] {
    var area = display
    area.size.height -= top
    let boot = Notch(display: display, visible: area, inset: 0, builtIn: true)
    precondition(boot.attached == (top >= 32))
    let flat = Notch(display: display, visible: area, inset: 0)
    precondition(!flat.attached && flat.header >= 24 && flat.header <= 32)
    for inset: CGFloat in [32, 37, 38] {
      let left = CGRect(x: display.minX, y: display.maxY - inset, width: 769, height: inset)
      let right = CGRect(x: display.minX + 975, y: left.minY, width: 753, height: inset)
      let notch = Notch(display: display, visible: area, inset: inset, left: left, right: right)
      let rest = notch.frame(notch.rest)
      precondition(notch.attached && notch.cameraWidth == 206 && rest.height == inset)
      // Both signs stand beside the camera, never behind it.
      precondition(rest.minX + Notch.pocket <= left.maxX && rest.maxX - Notch.pocket >= right.minX)
      precondition(rest.width - notch.cameraWidth <= 80)
      precondition(rest.contains(notch.tip) && notch.tip.x < left.maxX)
      for one in [notch, flat, boot] {
        for row in [CGSize.zero, CGSize(width: 444, height: 41), CGSize(width: 319, height: 400), CGSize(width: Notch.open, height: one.room)] {
          let frame = one.frame(one.size(row: row))
          precondition(display.contains(frame) && frame.maxY == display.maxY)
          precondition(near(frame.midX, one.center) && frame.height >= one.header + row.height)
        }
      }
      let fallback = Notch(display: display, visible: area, inset: inset)
      precondition(fallback.attached && fallback.center == display.midX && fallback.frame(fallback.rest).height == inset)
      // The corners grow with the height without a jump, and always fit.
      var last = notch.corner(inset)
      for height in stride(from: inset, through: inset + 500, by: 1) {
        let corner = notch.corner(height)
        precondition(corner >= last - 0.001 && corner - last < 0.5 && corner <= height / 2 && notch.shoulder(height) <= 11)
        last = corner
      }
    }
  }
}
// A small display still has the whole panel on it.
let small = Notch(display: CGRect(x: 0, y: 0, width: 1024, height: 640), visible: CGRect(x: 0, y: 0, width: 1024, height: 616), inset: 0)
precondition(small.display.contains(small.frame(small.size(row: CGSize(width: Notch.open, height: small.room)))))

// ── Beside the mouse ─────────────────────────────────────────────────────

let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117), figure = CGSize(width: 40, height: 37)
func drawn(_ tip: CGPoint) -> CGRect { CGRect(x: tip.x, y: tip.y - figure.height, width: figure.width, height: figure.height) }
for cursor: CGFloat in [1, 1.56, 3] {
  for x in stride(from: CGFloat(0), through: 1728, by: 36) {
    for y in stride(from: CGFloat(0), through: 1117, by: 31) {
      var way = Beside()
      let mouse = CGPoint(x: x, y: y), at = drawn(way.tip(mouse: mouse, size: figure, screen: screen, cursor: cursor))
      precondition(screen.contains(at), "\(mouse) \(at)")
      // Never under the point that clicks, and nowhere near it.
      precondition(!at.insetBy(dx: -3, dy: -3).contains(mouse), "\(mouse) \(at)")
    }
  }
}
do {
  var way = Beside()
  let middle = way.tip(mouse: CGPoint(x: 800, y: 600), size: figure, screen: screen)
  precondition(middle.x > 800 && middle.y < 600 && !way.left && !way.above)
  _ = way.tip(mouse: CGPoint(x: 1720, y: 5), size: figure, screen: screen)
  precondition(way.left && way.above)
  // A hand that trembles at the border does not make it change sides again and again.
  var changes = 0, was = true
  for step in 0..<200 {
    _ = way.tip(mouse: CGPoint(x: 1664 + CGFloat(step % 2) * 6, y: 600), size: figure, screen: screen)
    if way.left != was { changes += 1; was = way.left }
  }
  precondition(changes <= 1)
}
// The spring comes to rest, so that nothing has to run afterwards.
var spring = Spring(0, response: 0.25, damping: 0.8)
spring.goal = 900
var pictures = 0
while !spring.still { spring.step(1 / 60); pictures += 1; precondition(pictures < 90) }
precondition(spring.value == 900)

// ── Flights ──────────────────────────────────────────────────────────────

for to in [CGPoint(x: 1500, y: 900), CGPoint(x: 90, y: 80), CGPoint(x: 700, y: 1000)] {
  let from = CGPoint(x: 700, y: 300)
  var flight = Flight(from: from, to: to, now: 10)
  precondition(flight.at(10).point == from && flight.seconds <= 0.62 && flight.seconds >= 0.2)
  let end = flight.at(10 + flight.seconds + 0.001)
  precondition(end.over && near(end.point.x, to.x) && near(end.point.y, to.y) && near(end.swell, 1) && near(end.angle, 0))
  let half = flight.at(10 + flight.seconds / 2).point, line = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
  precondition(hypot(half.x - line.x, half.y - line.y) > 8 && hypot(half.x - line.x, half.y - line.y) < 40)
  // The place it goes to moves away while it is flying: it lands there, without a jump at the end.
  flight.to = CGPoint(x: to.x + 60, y: to.y - 20)
  let late = flight.at(10 + flight.seconds * 0.98).point
  precondition(flight.at(20).point == flight.to && hypot(late.x - flight.to.x, late.y - flight.to.y) < 3)
}
// It is beside the mouse in every app: over a large window, in full screen, while music plays.
for (full, playing, still) in [(false, true, 500.0), (false, false, 0), (true, false, 90), (true, false, 9)] { precondition(!Veil.hides(fullScreen: full, playing: playing, still: still)) }
// Only what has the whole display to itself and plays is left alone, and only while the mouse rests.
precondition(Veil.hides(fullScreen: true, playing: true, still: 4))
precondition(!Veil.hides(fullScreen: true, playing: true, still: 1))

// ── Taps and holds ───────────────────────────────────────────────────────

func run(_ taps: Int, _ events: [(TapReader.Event?, Double)]) -> [TapReader.Act] {
  var reader = TapReader(taps: taps), out: [TapReader.Act] = []
  for (event, time) in events {
    // The timer the app sets rings on its own.
    if let deadline = reader.deadline, deadline <= time, let act = reader.tick(at: deadline) { out.append(act) }
    if let event, let act = reader.take(event, at: time) { out.append(act) }
  }
  return out
}
precondition(run(1, [(.down, 0), (.up, 0.09)]) == [.tap])
precondition(run(1, [(.down, 0), (.up, 0.22)]) == [.tap])
precondition(run(1, [(.down, 0), (.up, 1.4)]) == [.holdBegan, .holdEnded])
precondition(run(1, [(.down, 0), (.other, 0.1), (.up, 0.2)]) == [])                   // Option+E
precondition(run(1, [(.down, 0), (.other, 0.1), (.up, 2)]) == [])                     // Option, dragging a file
precondition(run(1, [(.down, 0), (.other, 0.8), (.up, 2)]) == [.holdBegan, .holdCancelled])
precondition(run(1, [(.other, 0), (.up, 0.1), (.down, 0.2), (.up, 0.3)]) == [.tap])
precondition(run(1, [(.down, 0), (.up, 0.1), (.down, 0.2), (.up, 0.3)]) == [.tap, .tap])
precondition(run(1, [(.down, 0), (.other, 0.1), (.up, 0.2), (.down, 0.4), (.up, 0.5)]) == [.tap])
precondition(run(2, [(.down, 0), (.up, 0.1)]) == [])
precondition(run(2, [(.down, 0), (.up, 0.1), (.down, 0.25), (.up, 0.33)]) == [.tap])
precondition(run(2, [(.down, 0), (.up, 0.1), (.down, 0.9), (.up, 1)]) == [])          // too slow for a double tap
precondition(run(2, [(.down, 0), (.up, 0.1), (.other, 0.15), (.down, 0.25), (.up, 0.33)]) == [])
precondition(run(2, [(.down, 0), (.up, 0.1), (.down, 0.25), (.up, 1.5)]) == [.holdBegan, .holdEnded])
precondition(run(2, [(.down, 0), (.up, 1.5), (.down, 1.6), (.up, 1.7)]) == [])
do { // nothing is asked of a timer while no key is down
  var reader = TapReader()
  precondition(reader.deadline == nil)
  _ = reader.take(.down, at: 5)
  precondition(abs(reader.deadline! - 5.24) < 1e-9 && reader.tick(at: 5.1) == nil)
  _ = reader.take(.other, at: 5.1)
  precondition(reader.deadline == nil)
}

// ── Which shortcut ───────────────────────────────────────────────────────

let clean = Shortcuts.offers(installed: [], globeFree: true)
precondition(clean.map(\.chord) == Chord.offered && clean.allSatisfy { $0.clash == nil } && clean[0].chord == .rightOption)
let busy = Shortcuts.offers(installed: ["com.openai.chat", "com.electron.wispr-flow", "com.humansongs.clicky"], held: ["Control+Space": "macOS"], globeFree: true)
precondition(busy.filter { $0.clash == nil }.map(\.chord) == [.rightOption, .rightCommand])
precondition(busy.first { $0.chord == .controlSpace }?.clash == "macOS uses it")
precondition(busy.first { $0.chord == .optionSpace }?.clash?.contains("ChatGPT") == true)
precondition(Set(busy.map(\.chord.name)) == Set(Chord.offered.map(\.name)))
precondition(Shortcuts.offers(installed: [], globeFree: false).last?.chord == .globe)
precondition(Shortcuts.offers(installed: [], held: ["Right Option": "Another app"], globeFree: true)[0].chord == .rightCommand)
for chord in Chord.offered + [.spare] {
  let data = try JSONEncoder().encode(chord)
  let back = try JSONDecoder().decode(Chord.self, from: data)
  precondition(back == chord && back.name == chord.name && (chord.kind == .combination || chord.mask != 0))
}
precondition(Chord.spare.name == "Control+Option+G" && Chord.rightOption.action == "Tap Right Option")

// ── Captions ─────────────────────────────────────────────────────────────

let width = { (text: String) in CGFloat(text.count) }
let long = "One two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty and so on until the end of it"
let lines = CaptionPace.lines(long, fit: 24, width: width)
precondition(lines.allSatisfy { $0.joined(separator: " ").count <= 24 } && lines.flatMap { $0 }.joined(separator: " ") == long)
// While it is being written, lines that are there never change.
for count in stride(from: 5, to: long.count, by: 3) {
  let part = CaptionPace.lines(String(long.prefix(count)), fit: 24, width: width)
  precondition(Array(part.dropLast()) == Array(lines.prefix(part.count - 1)))
}
precondition(CaptionPace.lines("a\n\nb c", fit: 24, width: width) == [["a"], ["b", "c"]])
precondition(CaptionPace.lines("unbelievablylongsinglewordthatdoesnotfit x", fit: 10, width: width).count == 2)
let even = CaptionPace.balanced("The tower is three hundred and thirty metres tall now", fit: 48, width: width).map { $0.joined(separator: " ").count }
precondition(even.count == 2 && abs(even[0] - even[1]) < 12)
precondition(CaptionPace.balanced("Short", fit: 48, width: width) == [["Short"]])
precondition(CaptionPace.plain("## Plan\n- **Buy** `milk`\n- See [the list](https://example.com)") == "Plan\n• Buy milk\n• See the list")

var pace = CaptionPace()
pace.set(lines)
pace.ended = true
var time = 0.0, tops: [Double] = []
while !pace.over {
  let before = pace
  pace.step(0.05)
  time += 0.05
  precondition(pace.words >= before.words && pace.top >= before.top && pace.top - before.top <= 1)
  // Never more than three lines, and no line leaves before there was time to read it.
  precondition(pace.words <= lines.prefix(pace.top + CaptionPace.shown).reduce(0) { $0 + $1.count })
  if pace.top > before.top { tops.append(time) }
  precondition(time < 60)
}
precondition(pace.words == pace.total && pace.top == lines.count - CaptionPace.shown && tops.count == pace.top)
precondition(time >= Double(long.count) / CaptionPace.reading && time < Double(long.count) / CaptionPace.reading + 6)
// Without an end it waits for the rest instead of leaving.
var open = CaptionPace()
open.set([["Still", "going"]])
for _ in 0..<400 { open.step(0.05) }
precondition(!open.over && open.words == 2)
open.ended = true
for _ in 0..<60 { open.step(0.05) }
precondition(open.over)

// ── Words while somebody talks ───────────────────────────────────────────

// The quick ears stand still: the other ones are shown before three words are missing, and nothing jumps to and fro.
do {
  var words = Ahead()
  precondition(words.hear("", first: true) == nil)
  precondition(words.hear("open", first: true) == "open" && words.hear("open", first: true) == nil)
  precondition(words.hear("open my", first: false) == nil) // one word more is no reason to change
  precondition(words.hear("open my calendar", first: false) == "open my calendar")
  precondition(words.hear("open my", first: true) == nil) // still behind
  precondition(words.hear("open my calendar and", first: false) == "open my calendar and")
  precondition(words.hear("Open my calendar and tell", first: true) == "Open my calendar and tell") // it is back in front
  precondition(words.hear("open my calendar and tell me", first: false) == nil && words.other == "open my calendar and tell me")
  // When neither of them finishes, whoever has heard more counts, not half a sentence.
  precondition(words.most == "open my calendar and tell me")
  _ = words.hear("Open my calendar and tell me what is on", first: true)
  precondition(words.most == "Open my calendar and tell me what is on")
}
do { // nothing at all from the quick ones
  var words = Ahead()
  precondition(words.hear("close", first: false) == nil && words.hear("close every window", first: false) == "close every window")
}
// The end of a sentence is not waited for longer than was said, and not longer than it takes.
do {
  let waited = DispatchSemaphore(value: 0)
  Task.detached {
    let begun = Date(), late = await Ending { try? await Task.sleep(nanoseconds: 3_000_000_000); return "late" }.words(within: 0.2)
    precondition(late == nil && Date().timeIntervalSince(begun) < 1)
    let soon = await Ending { "soon" }.words(within: 5)
    precondition(soon == "soon" && Date().timeIntervalSince(begun) < 1.5)
    waited.signal()
  }
  waited.wait()
}

// ── The figures ──────────────────────────────────────────────────────────

// Somebody with legs runs to the nearer side, stays there, and never stands on the point that clicks.
do {
  let body = CGSize(width: 70, height: 74)
  for x in stride(from: CGFloat(0), through: 1728, by: 48) {
    for y in stride(from: CGFloat(0), through: 1117, by: 45) {
      for from: CGFloat in [0, x - 90, x + 90, 1728] {
        var way = Beside()
        let mouse = CGPoint(x: x, y: y), tip = way.tip(mouse: mouse, size: body, screen: screen, near: from)
        let at = CGRect(x: tip.x, y: tip.y - body.height, width: body.width, height: body.height)
        precondition(screen.contains(at) && !at.insetBy(dx: -3, dy: -3).contains(mouse), "\(mouse) \(at)")
        if x > 200 && x < 1500 { precondition(way.left == (from < x), "\(mouse) from \(from)") }
      }
    }
  }
  var way = Beside(), changes = 0, was = false
  for step in 0..<200 {
    _ = way.tip(mouse: CGPoint(x: 800, y: 600), size: body, screen: screen, near: 800 + CGFloat(step % 2 == 0 ? 20 : -20))
    if way.left != was { changes += 1; was = way.left }
  }
  precondition(changes == 0)
}

// A spring ends at the same place at every frame rate, comes to rest, and survives a long pause.
for (swing, held) in [(Float(0.1), Float(1)), (0.3, 0.6), (0.5, 0.35)] {
  var ends: [Float] = []
  for rate in [30, 60, 120] {
    var sway = Sway(0, swing, held)
    for _ in 0..<rate / 5 { sway.to(1, 1 / Float(rate)) }
    ends.append(sway.value)
    var pictures = 0
    while !sway.still { sway.step(1 / Float(rate)); pictures += 1; precondition(pictures < rate * 4) }
    precondition(sway.value == 1 && sway.speed == 0)
  }
  precondition(abs(ends[0] - ends[1]) < 0.002 && abs(ends[1] - ends[2]) < 0.002, "\(ends)")
  var late = Sway(0, swing, held)
  late.kick(40)
  late.to(1, 30)
  precondition(late.value == 1)
}
// A foot on the ground goes back evenly, so that it does not slide, and only a lifted one goes forward.
do {
  var last = Step(0, ground: 0.6)
  for i in 1..<100 {
    let now = Step(Float(i) / 100, ground: 0.6)
    precondition(now.down ? now.lift == 0 && now.along < last.along : now.lift >= 0 && (last.down || now.along > last.along)) // it leaves the ground at height 0
    precondition(abs(now.along - last.along) < 0.05)
    last = now
  }
}
// An animation goes through its points and past none of them.
do {
  let keys = Keys((0, 0), (0.2, -0.3), (0.5, 1), (0.8, 1), (1, 0))
  for (at, value) in [(Float(0), Float(0)), (0.2, -0.3), (0.5, 1), (0.8, 1), (1, 0), (-1, 0), (7, 0)] { precondition(abs(keys.at(at) - value) < 0.0001) }
  for i in 0...100 { let v = keys.at(Float(i) / 100); precondition(v >= -0.3001 && v <= 1.0001) }
  precondition(keys.end == 1)
}

#if LOOKS
// ── Puppets ──────────────────────────────────────────────────────────────

let plan = """
{"size":[256,256],"solid":[4,4],"moves":"walk","colors":["8F57C6"],"views":{"front":{"box":[-0.2,0,0.2,1],
"joints":[{"name":"hips","at":[0,0.35]},{"name":"chest","at":[0,0.4],"on":"hips"},{"name":"head","at":[0,0.6],"on":"chest"},{"name":"a","at":[-0.08,0.5],"on":"chest"},{"name":"b","at":[-0.14,0.42],"on":"a"},{"name":"c","at":[-0.15,0.32],"on":"b"}],
"limbs":[{"name":"main","joints":["a","b","c"],"role":"hand","bend":1}],"points":{"face":{"at":[0,0.75],"on":"head"},"chin":{"at":[-0.02,0.62],"on":"head"}},
"layers":[{"name":"back","rect":[0,0,40,40],"at":[-0.2,0.5,0.4,0.4],"on":"head","depth":-0.06},
{"name":"strand","rect":[40,0,10,60],"at":[-0.2,0.45,0.04,0.35],"on":"head","depth":0.05,"hang":{"from":[-0.18,0.8],"to":[-0.18,0.45],"links":3}},
{"name":"skirt","rect":[60,0,60,40],"at":[-0.15,0.15,0.3,0.25],"on":"hips","hang":{"from":[0,0.4],"to":[0,0.15],"links":2,"most":0.16,"spread":0.2}},
{"name":"arm","rect":[120,0,20,60],"at":[-0.18,0.3,0.12,0.22],"limb":"main"},
{"name":"eye","rect":[0,60,20,20],"at":[-0.1,0.7,0.06,0.06],"on":"head","depth":0.16,"swap":"eyes.open"},
{"name":"iris","rect":[20,60,10,10],"at":[-0.085,0.71,0.03,0.04],"on":"head","depth":0.16,"swap":"eyes.open","mask":"eye","look":[0.014,0.01]},
{"name":"shut","rect":[40,60,20,20],"at":[-0.1,0.7,0.06,0.06],"on":"head","depth":0.16,"swap":"eyes.closed"}]}}}
"""
let art = try! JSONDecoder().decode(PuppetArt.self, from: Data(plan.utf8)), rig = Rig(art.views["front"]!, size: V2(256, 256), solid: V2(4, 4))
func corners(_ rig: Rig) -> [String: [CardPoint]] {
  var all = Array(repeating: CardPoint(), count: rig.count), out: [String: [CardPoint]] = [:], first = 0
  all.withUnsafeMutableBufferPointer { rig.write($0.baseAddress!, whole: Lay(), clear: 1) }
  for layer in rig.view.layers { let n = layer.limb != nil ? 39 : layer.hang != nil ? 44 : 4; out[layer.name] = Array(all[first..<first + n]); first += n }
  precondition(first == rig.count)
  return out
}
func middle(_ points: [CardPoint]) -> V2 { points.reduce(V2()) { $0 + $1.at } / Float(points.count) }
do { // at rest everything is where it was drawn, and nothing that is not to be seen is drawn
  let rest = corners(rig)
  for layer in rig.view.layers where layer.name != "shut" {
    let at = rest[layer.name]!.map(\.at), low = at.reduce(V2(9, 9), simd_min), high = at.reduce(V2(-9, -9), simd_max)
    precondition(simd_distance(low, V2(layer.at[0], layer.at[1])) < 0.0005 && simd_distance(high, V2(layer.at[0] + layer.at[2], layer.at[1] + layer.at[3])) < 0.0005, "\(layer.name) \(low) \(high)")
  }
  precondition(rest["shut"]!.allSatisfy { $0.clear == 0 } && rest["eye"]!.allSatisfy { $0.clear == 1 })
  // What is nearer moves further when the head turns, and what is behind goes the other way.
  rig.turn = 0.3
  let turned = corners(rig), eye = middle(turned["eye"]!).x - middle(rest["eye"]!).x, back = middle(turned["back"]!).x - middle(rest["back"]!).x
  precondition(eye > 0.03 && back < -0.01, "\(eye) \(back)")
  rig.turn = 0
  // The iris goes with the look, and what it is seen through stays where the white of the eye is.
  rig.look = V2(1, 0)
  let looks = corners(rig)
  precondition(abs(middle(looks["iris"]!).x - middle(rest["iris"]!).x - 0.014) < 0.0005 && middle(looks["eye"]!) == middle(rest["eye"]!))
  let p = looks["iris"]![0], e = art.views["front"]!.layers[4], inside = (p.at - V2(e.at[0], e.at[1])) / V2(e.at[2], e.at[3])
  precondition(simd_distance(p.mask * 256, V2(e.rect[0] + inside.x * e.rect[2], e.rect[1] + (1 - inside.y) * e.rect[3])) < 0.05)
  rig.look = V2()
}
do { // a hand reaches its place, gets no longer than it may, and is never lost
  var dice = Dice(3)
  for _ in 0..<600 {
    let goal = V2(dice.roll(-0.6, 0.4), dice.roll(0.1, 0.9)), from = V2(-0.08, 0.5), long: Float = 0.1 + 0.1005
    rig.solve(); rig.reach("main", goal, stretch: 1.3)
    let end = rig.end("main"), far = simd_distance(end, from)
    precondition(end.x.isFinite && far <= long * 1.305, "\(far)")
    if simd_distance(goal, from) < long * 1.28 { precondition(simd_distance(end, goal) < 0.0015, "\(goal) \(end)") }
    for point in corners(rig)["arm"]! { precondition(simd_distance(point.at, from) < long * 1.3 + 0.10) }
  }
  rig.solve()
}
do { // whatever happens to it, hair keeps out of the face, the skirt stays down, and all comes to rest
  var dice = Dice(8)
  let rest = corners(rig)
  for i in 0..<900 {
    rig.set("head", turn: dice.roll(-0.2, 0.2)); rig.solve()
    rig.swing(dice.roll(0.004, 0.05), carried: V2(i < 450 ? dice.roll(-16, 16) : (i / 60) % 2 == 0 ? 14 : -14, dice.roll(-14, 14)), spin: dice.roll(-20, 20))
    rig.set("head"); rig.solve()
    let now = corners(rig)
    for (a, b) in zip(now["strand"]!, rest["strand"]!) { precondition(a.at.x.isFinite && a.at.x < b.at.x + 0.060, "\(a.at) \(b.at)") }
    let lowest = now["skirt"]!.map(\.at.y).min()!, wide = now["skirt"]!.map { abs($0.at.x) }.max()!
    precondition(lowest < 0.15 + 0.022 && wide < 0.235, "\(lowest) \(wide)")
  }
  for _ in 0..<400 { rig.swing(1 / 60, carried: V2()) }
  precondition(rig.still)
  for (a, b) in zip(corners(rig)["strand"]!, rest["strand"]!) { precondition(simd_distance(a.at, b.at) < 0.002) }
}
for light in [false, true] { // faces change without a hole between them
  var swap = Turns(["open", "half", "closed"], light: light), dice = Dice(2)
  for i in 0..<400 {
    swap.to([["closed"], ["nothing", "half"], ["open"], ["nothing"]][(i / 7) % 4], dice.roll(0.005, 0.03))
    let most = swap.clear.max()!, all = swap.clear.reduce(0, +)
    precondition(light ? all >= 0.99 || most > 0.2 : swap.clear.allSatisfy { $0 >= 0 && $0 <= 1 } && all >= 0.999, "\(swap.clear)")
  }
  for _ in 0..<60 { swap.to(["closed"], 1 / 60) }
  precondition(swap.still && swap.clear == [0, 0, 1])
}
do { let lay = Lay.turn(0.7, about: V2(0.2, 0.3), size: V2(-1.3, 0.8), to: V2(0.5, -0.1)), p = V2(0.37, -0.6); precondition(simd_distance(lay.back.at(lay.at(p)), p) < 1e-5 && simd_distance(lay.at(V2(0.2, 0.3)), V2(0.5, -0.1)) < 1e-6) }
#endif

// ── Two recognisers, one sentence ────────────────────────────────────────

do {
  let names = ["Figma", "Claude Code", "Priya", "Nguyen", "DaVinci Resolve", "Ghostty", "Inter"]
  for (first, second, both) in [
    ("Open Claude Codan. Start a new session.", "open Claude Code and start a new session", "open Claude Code and start a new session."),
    ("Open Ghosty and run the build script.", "Open Ghostty and run the bill script", "Open Ghostty and run the build script."),
    ("Move the meeting with wind to Thursday at 3.", "Move the meeting with Nguyen to Thursday at three", "Move the meeting with Nguyen to Thursday at 3."),
    ("Set the font to enter and make the title bigger.", "Set the phone to Inter and make the title bigger", "Set the font to Inter and make the title bigger."),
    ("Close all the tabs.", "Close all the taps", "Close all the tabs."), // no name in it: the first one
    ("Send Priya the invoice.", "Send Prya the invoice", "Send Priya the invoice."),
    ("Go to", "", "Go to"),
  ] { let got = TwoEars.together(first, second, names); precondition(got.lowercased() == both.lowercased(), "\(got) instead of \(both)") }
}

// ── A video on this Mac, or somebody in the room ─────────────────────────

// How loud a room is and how loud the Mac plays, twenty times a second. The speakers arrive
// 18 dB quieter and a tenth of a second late; whoever talks is clearly louder than that.
do {
  var seed: UInt64 = 7
  func chance() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 24) }
  func speech(_ steps: Int, _ loud: Float) -> [Float] { // syllables and pauses
    var all: [Float] = []
    while all.count < steps { let long = 3 + Int(chance() * 9), level = loud - chance() * 9; all += (0..<long).map { _ in level - chance() * 3 }; if chance() < 0.4 { all += (0..<2 + Int(chance() * 6)).map { _ in -90 } } }
    return Array(all.prefix(steps))
  }
  func taken(film: Bool, phones: Bool, talks: Range<Int>?) -> [Range<Int>] {
    let steps = 900, out = film ? speech(steps, -18) : [Float](repeating: -90, count: steps), voice = speech(steps, -20)
    var gate = SpeechGate(), echo = Echo(), from: Int?, quiet = 0, all: [Range<Int>] = []
    for step in 0..<steps {
      let speakers = !phones && step > 1 ? out[step - 2] - 18 : -90, person = talks?.contains(step) == true ? voice[step] : -90, room = -62 + chance() * 3
      let mic = 10 * log10(pow(10, speakers / 10) + pow(10, person / 10) + pow(10, room / 10))
      echo.hear(mic, [step > 0 ? out[step - 1] : -90, out[step]])
      gate.hear(echo.here ? min(mic, gate.floorLevel) : mic, seconds: 0.05)
      if gate.talking { quiet = 0; from = from ?? step } else if let begun = from {
        quiet += 1
        if quiet > 9 { if echo.share(step - begun) < 0.6 { all.append(begun..<(step - 9)) }; from = nil }
      }
    }
    return all
  }
  precondition(taken(film: true, phones: false, talks: nil).isEmpty, "a film was taken for somebody")
  for (film, phones) in [(false, false), (true, false), (true, true)] {
    let all = taken(film: film, phones: phones, talks: 500..<620)
    precondition(all.contains { $0.overlaps(500..<620) } && all.allSatisfy { $0.overlaps(500..<620) }, "film \(film), headphones \(phones): \(all)")
  }
}

// The recogniser hears a sentence from a little before its first sound, and silence instead of the film.
do {
  var passage = Passage<Int>(), heard: [Int] = []
  func take(_ pieces: ClosedRange<Int>, talking: Bool, theirs: Bool) { for piece in pieces { heard += passage.take(piece, 0.05, talking: talking, theirs: theirs).map { $0.silent ? -$0.sound : $0.sound } } }
  take(1...30, talking: false, theirs: false)
  take(31...33, talking: true, theirs: false)
  precondition(heard == Array(17...33), "a quiet room: \(heard)")
  (passage, heard) = (Passage(), [])
  take(1...30, talking: false, theirs: true)
  take(31...40, talking: true, theirs: false)   // somebody talks over the film
  take(41...60, talking: true, theirs: true)    // the film alone
  take(61...62, talking: true, theirs: false)   // and somebody again
  precondition(heard.first! >= 24 && heard.first! <= 26, "the film from before the sentence was heard: \(heard)")
  precondition(heard.map(abs) == Array(heard.first!...62), "something is missing: \(heard)")
  precondition(heard.filter { $0 < 0 } == (41...54).map { -$0 }, "the film in between was heard: \(heard)")
}

// ── What an interrupted start leaves behind ─────────────────────────────

do {
  let files = FileManager.default, folder = files.temporaryDirectory.appendingPathComponent("glide-leftovers-\(getpid())"), inner = folder.appendingPathComponent("26C62/B1AB")
  defer { try? files.removeItem(at: folder) }
  let ended = Process(); ended.executableURL = URL(fileURLWithPath: "/usr/bin/true"); try ended.run(); ended.waitUntilExit()
  let left = "F908.tmp.\(ended.processIdentifier)_535083554880.bundle", now = "F908.tmp.\(getpid())_7.bundle", whole = "F908.bundle", odd = "notes.tmp.txt"
  for name in [left, now, whole, odd] { try files.createDirectory(at: inner.appendingPathComponent(name).appendingPathComponent("H13S.bundle/main"), withIntermediateDirectories: true) }
  precondition(Leftovers.sweep(folder) == 1)
  precondition(try! Set(files.contentsOfDirectory(atPath: inner.path)) == [now, whole, odd], "only what nobody works on any more")
  precondition(Leftovers.sweep(folder.appendingPathComponent("nothing")) == 0 && Leftovers.sweep(nil) == 0)
}

