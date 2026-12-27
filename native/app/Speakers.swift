// What this Mac plays, for voice mode only as loudness. The microphone hears a video as well as somebody
// in the room; with this, Echo.swift can tell them apart. macOS gives the sound under the
// same permission as the pictures of the screen. None of it is kept or sent.

import AVFoundation
import CoreAudio
import ScreenCaptureKit

final class Speakers: NSObject, SCStreamOutput, SCStreamDelegate {
  private let queue = DispatchQueue(label: "glide.speakers")
  private var stream: SCStream?, starting = false, wanted = false, failed = Date.distantPast
  private var levels: [(at: Date, level: Float)] = [], own: [(at: Date, level: Float)] = [], sum: Float = 0, count = 0
  private(set) var runs = false

  // Another app has its sound on. It may be silent all the same. The first question is quick, the second one is not.
  static var others: Bool {
    guard device else { return false }
    guard #available(macOS 14.2, *) else { return true }
    func value<T>(_ id: AudioObjectID, _ what: AudioObjectPropertySelector, _ start: T) -> T? {
      var at = AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), found = start, size = UInt32(MemoryLayout<T>.size)
      return AudioObjectGetPropertyData(id, &at, 0, nil, &size, &found) == noErr ? found : nil
    }
    var at = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), size: UInt32 = 0
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(system, &at, 0, nil, &size) == noErr else { return true }
    var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &at, 0, nil, &size, &list) == noErr else { return true }
    return list.contains { value($0, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1 && value($0, kAudioProcessPropertyPID, pid_t(0)) != getpid() }
  }

  private static var device: Bool {
    var at = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), out = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &at, 0, nil, &size, &out) == noErr else { return true }
    var runs: UInt32 = 0
    at.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
    size = UInt32(MemoryLayout<UInt32>.size)
    return AudioObjectGetPropertyData(out, &at, 0, nil, &size, &runs) != noErr || runs != 0
  }

  let testing = ProcessInfo.processInfo.environment["GLIDE_SPEAKER_FILE"] != nil
  func listen(_ on: Bool) {
    if testing { return }
    queue.async {
      self.wanted = on
      if on { self.begin() } else { self.end() }
    }
  }
  private func begin() {
    guard stream == nil, !starting, Date().timeIntervalSince(failed) > 10, CGPreflightScreenCaptureAccess() else { return }
    starting = true
    SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { content, _ in
      self.queue.async {
        guard self.wanted, let display = content?.displays.first else { self.starting = false; return }
        let how = SCStreamConfiguration()
        how.capturesAudio = true
        how.excludesCurrentProcessAudio = true
        how.sampleRate = 16000
        how.channelCount = 1
        how.width = 2 // the sound does not come without a picture: the smallest one, once a minute
        how.height = 2
        how.minimumFrameInterval = CMTime(value: 60, timescale: 1)
        let one = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: how, delegate: self)
        do { try one.addStreamOutput(self, type: .audio, sampleHandlerQueue: self.queue) } catch { self.starting = false; return }
        one.startCapture { error in
          self.queue.async {
            self.starting = false
            if error != nil { self.failed = Date(); journal("speakers: cannot be heard"); return }
            if self.wanted { self.stream = one; self.runs = true } else { one.stopCapture { _ in } }
          }
        }
      }
    }
  }
  private func end() { stream?.stopCapture { _ in }; stream = nil; runs = false; levels = [] }
  func stream(_ stream: SCStream, didStopWithError error: Error) { queue.async { if self.stream === stream { self.stream = nil; self.runs = false } } }

  func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
    guard type == .audio else { return }
    // When these sounds were played, by the Mac's own clock.
    let begins = Date().addingTimeInterval(CMSampleBufferGetPresentationTimeStamp(buffer).seconds - CMClockGetTime(CMClockGetHostTimeClock()).seconds)
    try? buffer.withAudioBufferList { list, _ in
      guard let first = list.first, let data = first.mData?.assumingMemoryBound(to: Float.self) else { return }
      for index in 0..<Int(first.mDataByteSize) / 4 {
        sum += data[index] * data[index]
        count += 1
        if count == 800 { note(10 * log10(sum / 800 + 1e-9), begins.addingTimeInterval(Double(index) / 16000)); sum = 0; count = 0 }
      }
    }
  }
  private func note(_ level: Float, _ at: Date) {
    levels.append((at, level))
    if levels.count > 60 { levels.removeFirst(30) }
  }
  // Glide's own voice is not in that stream. Twenty steps a second, the last one ends at `end`.
  func spoke(_ steps: [Float], until end: Date) {
    queue.async {
      self.own += steps.enumerated().map { (end.addingTimeInterval(-0.05 * Double(steps.count - $0.offset)), $0.element) }
      self.own.removeFirst(max(0, self.own.count - 60))
    }
  }
  func test(_ level: Float) { queue.async { self.runs = true; self.note(level, Date()) } }

  // Something was to be heard just now. Some apps keep their sound on without a sound.
  var loud: Bool { queue.sync { levels.contains { $0.level > -60 && Date().timeIntervalSince($0.at) < 3 } } }

  // How loud it was in the steps before that moment, twenty a second, the newest one last.
  func levels(before: Date, _ steps: Int) -> [Float] {
    queue.sync {
      (0..<steps).reversed().map { step in
        let at = before.addingTimeInterval(-0.05 * Double(step))
        return [levels, own].compactMap { $0.last { $0.at <= at && $0.at > at.addingTimeInterval(-0.11) }?.level }.max() ?? -90
      }
    }
  }
}
