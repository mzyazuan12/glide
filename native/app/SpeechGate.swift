import AVFoundation

// Keep only a short history of levels, independent of the recogniser.
struct SpeechGate {
  private(set) var floorLevel: Float = -58
  private(set) var talking = false
  private(set) var quietFor = 1e9
  private var loud = 0, span = 0.0
  private var lately: [(level: Float, seconds: Double)] = []

  mutating func hear(_ level: Float, seconds: Double) {
    // The room: falls quickly, rises slowly, so a fan is not a voice.
    floorLevel += (level - floorLevel) * (level < floorLevel ? 0.25 : talking ? 0.002 : 0.02)
    // Somebody who talks breathes; music, a game or a fan goes on. What does not
    // stop for some seconds is the room, however loud it is.
    lately.append((level, seconds))
    span += seconds
    while let first = lately.first, lately.count > 128 || span - first.seconds > 2.4 { span -= first.seconds; lately.removeFirst() }
    if span > 2.2, let least = lately.min(by: { $0.level < $1.level })?.level { floorLevel = max(floorLevel, least) }
    floorLevel = min(max(floorLevel, -75), -20)
    // Hysteresis keeps a softer ending attached to a strong opening.
    let voice = level > (talking ? max(floorLevel + 4, -63) : max(floorLevel + 8, -59))
    loud = voice ? loud + 1 : 0
    quietFor = voice ? 0 : quietFor + seconds
    if !talking && loud >= 2 {
      talking = true
    } else if talking && quietFor > 0.25 {
      talking = false
    }
  }

  // Some dictation segments have no leading space. Keep punctuation,
  // contractions and scripts without word spaces intact.
  static func join(_ a: String, _ b: String) -> String {
    guard let last = a.last, let first = b.first, last.isASCII, first.isASCII,
          last.isLetter || last.isNumber || ".,!?".contains(last),
          first.isLetter || first.isNumber else { return a + b }
    return a + " " + b
  }
}

// How loud it is, in decibels.
extension AVAudioPCMBuffer {
  var level: Float { level(0..<Int(frameLength)) }
  // In steps of a twentieth of a second. The microphone gives a tenth at once.
  var levels: [Float] {
    let all = Int(frameLength), count = max(1, Int((Double(all) / format.sampleRate * 20).rounded()))
    return (0..<count).map { level((all * $0 / count)..<(all * ($0 + 1) / count)) }
  }
  private func level(_ part: Range<Int>) -> Float {
    guard let data = floatChannelData?[0], !part.isEmpty else { return -90 }
    var sum: Float = 0
    for index in part { sum += data[index * stride] * data[index * stride] }
    return 10 * log10(sum / Float(part.count) + 1e-9)
  }
}
