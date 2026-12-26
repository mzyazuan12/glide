// Is that somebody in the room, or a video on this Mac? The microphone hears both. Here are
// only the sums: how loud the microphone is, and how loud the Mac plays, twenty times a second
// in decibels. Where the two go up and down together, the sound comes from the speakers. That
// also tells how much quieter it arrives, and whatever is clearly louder than that is a person.

import Foundation

struct Echo {
  private(set) var gain: Float?          // what the microphone hears of the speakers, against what is played
  private(set) var here = false          // the sound right now comes from the speakers
  private var apart = 0                  // how often it played loudly and the microphone heard nothing of it: headphones
  var known: Bool { gain != nil || apart > 9 }
  private var mic: [Float] = [], out: [Float] = [], lag = 2, sure = 0, tail: Float = -90, lately: [Bool] = [], ticks = 0

  // The sound was off for a while. How loud it arrives stays likely, but has to be shown again.
  mutating func pause() { (mic, out, lately, tail, here, apart, sure) = ([], [], [], -90, false, 0, min(sure, 3)) }

  // `played`: the last steps of what the Mac plays. The newest ones may come late, so they are looked at again.
  mutating func hear(_ level: Float, _ played: [Float]) {
    mic.append(level)
    out.append(-90)
    for (index, one) in played.suffix(out.count).reversed().enumerated() { out[out.count - 1 - index] = one }
    if mic.count > 160 { mic.removeFirst(40); out.removeFirst(40) }
    ticks += 1
    if ticks % 2 == 0 { learn() }
    guard let gain else { here = false; lately = []; return }
    let from = max(0, out.count - 2 - lag), loudest = out[from..<max(from + 1, out.count - lag + 1 > out.count ? out.count : out.count - lag + 1)].max() ?? -90
    tail = max(tail - 2, loudest + gain) // a room takes a moment to fall silent
    lately.append(level < tail + Echo.over)
    if lately.count > 6 { lately.removeFirst() }
    if here { if lately.suffix(4).filter({ !$0 }).count >= 3 { here = false } } else if lately.suffix(5).filter({ $0 }).count >= 5 { here = tail > -70 }
  }
  private static let over: Float = 4.5 // so much louder than the speakers alone would be

  // How much of the last `count` steps the speakers explain, looking back with what is known by now.
  func share(_ count: Int) -> Float {
    guard let gain, count > 0, !mic.isEmpty else { return 0 }
    let first = max(0, mic.count - count), loudest = mic[first...].max() ?? -90
    var tail: Float = -90, all: Float = 0, theirs: Float = 0
    for index in max(0, first - 12)..<mic.count {
      let to = min(out.count - 1, max(0, index - lag + 1)), from = max(0, index - lag - 1)
      tail = max(tail - 2, (from <= to ? out[from...to].max()! : -90) + gain)
      guard index >= first, mic[index] > loudest - 20 else { continue }
      all += 1
      if mic[index] < tail + Echo.over { theirs += 1 }
    }
    return all == 0 ? 0 : theirs / all
  }

  private mutating func learn() {
    let count = min(mic.count - 8, 60)
    guard count >= 14 else { return }
    let heard = Array(mic.suffix(count)), top = out.suffix(count + 8).max()!
    guard top > -60 else { return }
    var best: (score: Float, lag: Int) = (-1, 0)
    for lag in 0...8 {
      let score = Echo.together(heard, Array(out[(out.count - count - lag)..<(out.count - lag)]), top - 30)
      if score > best.score { best = (score, lag) }
    }
    let played = Array(out[(out.count - count - best.lag)..<(out.count - best.lag)])
    if best.score > (count < 30 ? 0.9 : count < 50 ? 0.85 : 0.8) {
      // Only where it really plays: in a pause the microphone hears the room, however quiet the Mac is.
      let line = max(played.sorted()[count / 2], top - 25, -60), gains = played.indices.filter { played[$0] >= line }.map { heard[$0] - played[$0] }.sorted()
      guard gains.count >= 6, gains[0] < gains[gains.count - 1], gains[gains.count * 3 / 4] - gains[gains.count / 4] < 8 else { return }
      let now = gains[gains.count / 2]
      gain = gain.map { abs($0 - now) > 6 ? now : $0 * 0.7 + now * 0.3 } ?? now
      lag = best.lag
      sure = min(sure + 1, 12)
      apart = 0
    } else if gain == nil {
      if count >= 40, best.score < 0.5, played.filter({ $0 > -45 }).count > count / 3 { apart = min(apart + 1, 30) }
    } else if let gain, count >= 40, best.score < 0.35 {
      // Loud enough to be heard, and it is not: headphones, or another loudness.
      let room = heard.sorted()[count / 10], loud = played.filter { $0 + gain > room + 10 }.count
      if loud > count / 3 { sure -= 1; if sure <= 0 { self.gain = nil; sure = 0 } }
    }
  }

  // Do two curves go up and down together?
  private static func together(_ a: [Float], _ b: [Float], _ floor: Float) -> Float {
    let y = b.map { max($0, floor) }, n = Float(a.count), mx = a.reduce(0, +) / n, my = y.reduce(0, +) / n
    var xy: Float = 0, xx: Float = 0, yy: Float = 0
    for index in a.indices { let p = a[index] - mx, q = y[index] - my; xy += p * q; xx += p * p; yy += q * q }
    return xx < 1 || yy < 1 ? 0 : xy / (xx * yy).squareRoot()
  }
}

// What the recogniser gets to hear: a sentence, and a little from before it, so the first sound
// of a word is not missed. Where the speakers' own sound was, it gets silence.
struct Passage<Sound> {
  private var back: [Sound] = []
  mutating func take(_ sound: Sound, _ seconds: Double, talking: Bool, theirs: Bool) -> [(sound: Sound, silent: Bool)] {
    back.append(sound)
    if talking && !theirs { defer { back = [] }; return back.map { ($0, false) } }
    let most = theirs ? max(1, Int(0.35 / seconds)) : 14, old = back.prefix(max(0, back.count - most)) // that long it takes to notice somebody
    back.removeFirst(old.count)
    return talking ? old.map { ($0, true) } : []
  }
}
