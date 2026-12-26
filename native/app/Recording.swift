import AppKit
import CoreAudio

// Other apps that take in sound right now: a call, or an app you dictate to. What
// is said then is probably meant for them, so voice mode takes nothing of it.
enum Recording {
  private static func value<T>(_ id: AudioObjectID, _ what: AudioObjectPropertySelector, _ start: T) -> T? {
    var at = AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var found = start, size = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(id, &at, 0, nil, &size, &found) == noErr ? found : nil
  }
  static func others() -> [String] {
    guard #available(macOS 14.2, *) else { return [] }
    var at = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    let system = AudioObjectID(kAudioObjectSystemObject)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &at, 0, nil, &size) == noErr else { return [] }
    var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &at, 0, nil, &size, &list) == noErr else { return [] }
    return list.compactMap { process in
      guard value(process, kAudioProcessPropertyIsRunningInput, UInt32(0)) == 1, let pid = value(process, kAudioProcessPropertyPID, pid_t(0)), pid != getpid() else { return nil }
      // Siri, the speech services and Control Center listen too, and nobody talks to them.
      var name: Unmanaged<CFString>?
      var named = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), length = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
      let id = AudioObjectGetPropertyData(process, &named, 0, nil, &length, &name) == noErr ? (name?.takeRetainedValue() as String? ?? "") : ""
      guard !id.isEmpty, !id.hasPrefix("dev.glide."), !id.hasPrefix("com.apple.") || ["com.apple.FaceTime", "com.apple.VoiceMemos", "com.apple.QuickTimePlayerX", "com.apple.WebKit.GPU"].contains(id) else { return nil }
      return id
    }
  }
}
