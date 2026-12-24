import Foundation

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
precondition(Veil.hides(cursorShown: false, fullScreen: false, playing: false, still: 0))
precondition(Veil.hides(cursorShown: true, fullScreen: true, playing: true, still: 0))
precondition(Veil.hides(cursorShown: true, fullScreen: true, playing: false, still: 3))
precondition(!Veil.hides(cursorShown: true, fullScreen: true, playing: false, still: 1))
precondition(!Veil.hides(cursorShown: true, fullScreen: false, playing: true, still: 500))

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
precondition(run(1, [(.down, 0), (.up, 0.29)]) == [.tap])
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
  precondition(reader.deadline == 5.3 && reader.tick(at: 5.1) == nil)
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
