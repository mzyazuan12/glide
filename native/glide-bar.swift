// Glide.app: a small glass bar that takes a task, typed or spoken, and shows
// what is being done. It holds no model and no screen capture itself. The
// engine (src/bar.js, run with Node) starts when somebody types or talks and
// leaves again when nothing has happened for a while.
//
//   Control+Space      open the bar and listen; again: stop listening and, when
//                      nothing is being done, put the bar away. Settings has
//                      other shortcuts, and the first free one is chosen
//   Return             do it; while it works: change the task
//   Option+Return      do this afterwards
//   Esc                stop, or put the bar away
//
// Talking: macOS 26 and later use Apple's SpeechAnalyzer, older ones
// SFSpeechRecognizer. Both work on this Mac, without the internet.

import AppKit
import AVFoundation
import Carbon.HIToolbox
import Security
import Speech

let agentTag: Int64 = 0x474C4944 // on every event Glide sends itself (native/livedesk.m)
let yellow = NSColor(srgbRed: 1, green: 0.839, blue: 0.039, alpha: 1)

// ── Settings ─────────────────────────────────────────────────────────────

enum Settings {
  static let defaults = UserDefaults.standard
  static let models = ["anthropic:claude-haiku-5-5", "openrouter:anthropic/claude-haiku-5.5", "deepseek:deepseek-flash"]
  static var model: String { get { defaults.string(forKey: "model") ?? "" } set { defaults.set(newValue, forKey: "model") } }
  static var talk: Bool { get { defaults.bool(forKey: "talk") } set { defaults.set(newValue, forKey: "talk") } }
  static var shortcut: String { get { defaults.string(forKey: "shortcut") ?? "" } set { defaults.set(newValue, forKey: "shortcut") } }
  static func provider(_ model: String) -> String { String(model.split(separator: ":", maxSplits: 1).first ?? "") }
  static func needsKey(_ model: String) -> Bool { !["ollama", ""].contains(provider(model)) }

  // Keys live in the Mac's keychain, one per provider.
  private static func item(_ provider: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "Glide", kSecAttrAccount: provider] }
  static func key(for provider: String) -> String {
    var query = item(provider); query[kSecReturnData] = true
    var found: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return "" }
    return String(decoding: data, as: UTF8.self)
  }
  static func save(key: String, for provider: String) {
    SecItemDelete(item(provider) as CFDictionary)
    var query = item(provider); query[kSecValueData] = Data(key.utf8); query[kSecAttrLabel] = "Glide (\(provider))"
    SecItemAdd(query as CFDictionary, nil)
  }
}

// ── The engine ───────────────────────────────────────────────────────────

final class Engine {
  var onMessage: ([String: Any]) -> Void = { _ in }
  private var process: Process?
  private var input: FileHandle?
  private var pending = Data()
  private var idle: Timer?
  var busy = false { didSet { rest() } }

  private var folder: String { ProcessInfo.processInfo.environment["GLIDE_ENGINE"] ?? Bundle.main.resourcePath! + "/engine" }

  // Where Node is: written down when Glide was built, then the usual places.
  private var node: String? {
    let noted = (try? String(contentsOfFile: folder + "/node-path", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    return ([noted].compactMap { $0 } + ["/opt/homebrew/bin/node", "/usr/local/bin/node"]).first { FileManager.default.isExecutableFile(atPath: $0) }
  }

  func send(_ message: [String: Any]) {
    if process == nil && !start() { return }
    write(message)
    rest()
  }

  private func write(_ message: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
    try? input?.write(contentsOf: data + Data([10]))
  }

  private func start() -> Bool {
    guard let node else { onMessage(["type": "state", "state": "finished", "outcome": "error", "text": "Node is missing. Install it from nodejs.org, then run ./build.sh again."]); return false }
    let process = Process(), toEngine = Pipe(), fromEngine = Pipe()
    process.executableURL = URL(fileURLWithPath: node)
    process.arguments = ["--max-semi-space-size=2", folder + "/src/bar.js"]
    process.standardInput = toEngine
    process.standardOutput = fromEngine
    fromEngine.fileHandleForReading.readabilityHandler = { [weak self] handle in
      let data = handle.availableData
      if data.isEmpty { handle.readabilityHandler = nil; return }
      DispatchQueue.main.async { self?.read(data) }
    }
    process.terminationHandler = { [weak self] ended in DispatchQueue.main.async { self?.gone(ended) } }
    do { try process.run() } catch { return false }
    self.process = process
    input = toEngine.fileHandleForWriting
    pending = Data()
    let model = Settings.model, provider = Settings.provider(model)
    write(["type": "setup", "model": model, "key": Settings.needsKey(model) ? Settings.key(for: provider) : "", "helper": folder + "/bin/livedesk", "pid": Int(getpid())])
    return true
  }

  private func read(_ data: Data) {
    pending.append(data)
    while let end = pending.firstIndex(of: 10) {
      let line = pending[pending.startIndex..<end]
      if let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] { onMessage(message) }
      pending.removeSubrange(pending.startIndex...end)
    }
  }

  private func gone(_ ended: Process) {
    guard ended === process else { return }
    process = nil
    input = nil
    if busy { busy = false; onMessage(["type": "state", "state": "finished", "outcome": "error", "text": "The engine stopped by itself. Try again."]) }
  }

  // Nothing to do for a minute: give the memory back.
  private func rest() {
    idle?.invalidate()
    guard process != nil, !busy else { return }
    idle = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in self?.stop() }
  }

  func stop() {
    idle?.invalidate()
    try? input?.close()
    input = nil
    process = nil
  }
}

// ── Ears ─────────────────────────────────────────────────────────────────

// Turns sound into words. `final` words stay; `guess` replaces the last guess.
protocol Recogniser: AnyObject {
  var onWords: (_ final: String, _ guess: String) -> Void { get set }
  func start() async throws -> AVAudioFormat
  func feed(_ buffer: AVAudioPCMBuffer)
  func settle() async // everything heard so far becomes final
  func stop()
}

#if SPEECH26
@available(macOS 26.0, *)
final class NewRecogniser: Recogniser {
  var onWords: (String, String) -> Void = { _, _ in }
  private var analyzer: SpeechAnalyzer?
  private var sound: AsyncStream<AnalyzerInput>.Continuation?
  private var reader: Task<Void, Never>?

  func start() async throws -> AVAudioFormat {
    guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else { throw Problem("Talking does not work in this Mac's language yet. You can type instead.") }
    let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) { try await request.downloadAndInstall() }
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw Problem("macOS has no speech model ready. You can type instead.") }
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    try await analyzer.prepareToAnalyze(in: format)
    let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
    reader = Task { [weak self] in
      do {
        for try await result in transcriber.results {
          let text = String(result.text.characters), final = result.isFinal
          await MainActor.run { [weak self] in self?.onWords(final ? text : "", final ? "" : text) }
        }
      } catch { /* stopped */ }
    }
    try await analyzer.start(inputSequence: stream)
    self.analyzer = analyzer
    sound = continuation
    return format
  }

  func feed(_ buffer: AVAudioPCMBuffer) { sound?.yield(AnalyzerInput(buffer: buffer)) }
  func settle() async { try? await analyzer?.finalize(through: nil) }
  func stop() {
    sound?.finish()
    sound = nil
    let analyzer = analyzer
    self.analyzer = nil
    Task { await analyzer?.cancelAndFinishNow() }
    reader?.cancel()
  }
}
#endif

final class OldRecogniser: Recogniser {
  var onWords: (String, String) -> Void = { _, _ in }
  private let recogniser = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var hints: [String] = []
  private var newest = ""

  func start() async throws -> AVAudioFormat {
    let status = await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0) } }
    guard status == .authorized else { throw Problem("Turn on Speech Recognition for Glide in System Settings, Privacy & Security.") }
    guard let recogniser, recogniser.isAvailable, recogniser.supportsOnDeviceRecognition else { throw Problem("Talking does not work in this Mac's language yet. You can type instead.") }
    hints = Ears.names()
    await MainActor.run { self.listen() }
    return AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
  }

  private func listen() {
    guard let recogniser else { return }
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.requiresOnDeviceRecognition = true
    request.addsPunctuation = true
    request.taskHint = .dictation
    request.contextualStrings = Array(hints.prefix(100))
    self.request = request
    newest = ""
    task = recogniser.recognitionTask(with: request) { [weak self] result, _ in
      guard let self, let result, self.request === request else { return }
      self.newest = result.bestTranscription.formattedString
      self.onWords("", self.newest)
    }
  }

  func feed(_ buffer: AVAudioPCMBuffer) { request?.append(buffer) }
  // One request per sentence: what it has now is final, and the next begins.
  @MainActor func settle() async {
    guard !newest.isEmpty else { return }
    let words = newest
    task?.cancel()
    request?.endAudio()
    listen()
    onWords(words + " ", "")
  }
  func stop() { task?.cancel(); request?.endAudio(); request = nil; task = nil }
}

struct Problem: LocalizedError { let text: String; init(_ text: String) { self.text = text }; var errorDescription: String? { text } }

// The microphone. Quiet is thrown away here, so nothing is worked out while
// nobody talks; the half second before the first word is kept.
final class Ears {
  var onOpen: () -> Void = {}
  var onVoice: (Bool) -> Void = { _ in }
  var onLevel: (Float) -> Void = { _ in }
  var onWords: (String, String) -> Void = { _, _ in }
  private(set) var on = false
  private var engine: AVAudioEngine?
  private var recogniser: Recogniser?
  private var converter: AVAudioConverter?
  private var format: AVAudioFormat?
  private var before: [AVAudioPCMBuffer] = []  // the last half second of quiet
  private var early: [AVAudioPCMBuffer] = []   // sound from before the recogniser was ready
  private var floorLevel: Float = -58
  private var loud = 0, quietFor = 1e9, talking = false
  private var change: NSObjectProtocol?
  private let queue = DispatchQueue(label: "glide.ears")

  // Names somebody is likely to say; they help the older recogniser.
  static func names() -> [String] {
    var names = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
    for folder in ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"] {
      names += ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
    }
    return Array(NSOrderedSet(array: names + ["Glide"]).array.compactMap { $0 as? String }.prefix(150))
  }

  private func makeRecogniser() -> Recogniser {
    #if SPEECH26
    if #available(macOS 26.0, *), SpeechTranscriber.isAvailable { return NewRecogniser() }
    #endif
    return OldRecogniser()
  }

  func start() async throws {
    if on { return }
    let file = ProcessInfo.processInfo.environment["GLIDE_SOUND_FILE"] // tests: a recording instead of the microphone
    if file == nil { guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Problem("Turn on the Microphone for Glide in System Settings, Privacy & Security.") } }
    // The microphone opens first: what is said while the recogniser wakes up is kept.
    on = true
    if let file { play(file) } else { do { try open() } catch { stop(); throw Problem("The microphone could not be opened.") } }
    await MainActor.run { onOpen() }
    let recogniser = makeRecogniser()
    recogniser.onWords = { [weak self] final, guess in self?.onWords(final, guess) }
    do {
      let format = try await recogniser.start()
      guard on else { recogniser.stop(); return } // switched off meanwhile
      queue.async {
        self.recogniser = recogniser
        self.format = format
        self.early.forEach { self.convert($0) }
        self.early = []
      }
    } catch { stop(); throw error }
  }

  private func open() throws {
    let engine = AVAudioEngine(), input = engine.inputNode, from = input.outputFormat(forBus: 0)
    guard from.sampleRate > 0 else { throw Problem("") }
    input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(from.sampleRate * 0.05), format: from) { [weak self] buffer, _ in self?.take(buffer) }
    engine.prepare()
    try engine.start()
    self.engine = engine
    // Another microphone was plugged in or picked.
    change = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
      guard let self, self.on else { return }
      self.close()
      try? self.open()
    }
  }

  private func close() {
    if let change { NotificationCenter.default.removeObserver(change) }
    change = nil
    engine?.inputNode.removeTap(onBus: 0)
    engine?.stop()
    engine = nil
  }

  private func play(_ path: String) {
    guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)) else { return }
    let size = AVAudioFrameCount(file.processingFormat.sampleRate * 0.05)
    let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "glide.recording"))
    timer.schedule(deadline: .now(), repeating: 0.05)
    timer.setEventHandler { [weak self] in
      guard let self, self.on, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: size) else { timer.cancel(); return }
      if file.framePosition < file.length { try? file.read(into: buffer, frameCount: size) } else {
        buffer.frameLength = size // then silence, like a quiet room
        for channel in 0..<Int(buffer.format.channelCount) { for index in 0..<Int(size) { buffer.floatChannelData![channel][index] = Float.random(in: -0.0008...0.0008) } }
      }
      self.take(buffer)
    }
    timer.resume()
  }

  private func take(_ buffer: AVAudioPCMBuffer) {
    guard buffer.frameLength > 0 else { return }
    queue.async {
      if self.format != nil { self.convert(buffer) } else if self.on { self.early.append(buffer) }
    }
  }

  private func convert(_ buffer: AVAudioPCMBuffer) {
    guard let format else { return }
    if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
    guard let converter else { return }
    let ratio = format.sampleRate / buffer.format.sampleRate
    guard let ready = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32) else { return }
    var given = false
    converter.convert(to: ready, error: nil) { _, status in
      if given { status.pointee = .noDataNow; return nil }
      given = true
      status.pointee = .haveData
      return buffer
    }
    guard ready.frameLength > 0 else { return }
    hear(ready, level: Ears.level(buffer), seconds: Double(ready.frameLength) / format.sampleRate)
  }

  private static func level(_ buffer: AVAudioPCMBuffer) -> Float {
    guard let data = buffer.floatChannelData?[0] else { return -90 }
    var sum: Float = 0
    for index in 0..<Int(buffer.frameLength) { sum += data[index * buffer.stride] * data[index * buffer.stride] }
    return 10 * log10(sum / Float(buffer.frameLength) + 1e-9)
  }

  private func hear(_ buffer: AVAudioPCMBuffer, level: Float, seconds: Double) {
    // The room: falls quickly, rises slowly, so a fan is not a voice.
    floorLevel += (level - floorLevel) * (level < floorLevel ? 0.25 : talking ? 0.002 : 0.02)
    floorLevel = min(max(floorLevel, -75), -30)
    let voice = level > max(floorLevel + 9, -52)
    loud = voice ? loud + 1 : 0
    quietFor = voice ? 0 : quietFor + seconds
    if !talking && loud >= 2 {
      talking = true
      DispatchQueue.main.async { self.onVoice(true) }
      before.forEach { recogniser?.feed($0) }
      before = []
    } else if talking && quietFor > 0.22 {
      talking = false
      DispatchQueue.main.async { self.onVoice(false) }
    }
    if talking || quietFor < 1.2 { recogniser?.feed(buffer) } else {
      before.append(buffer)
      if before.count > 10 { before.removeFirst() }
    }
    let shown = pow(max(0, min(1, (level - max(floorLevel + 5, -50)) / 34)), 1.5)
    DispatchQueue.main.async { self.onLevel(shown) }
  }

  func settle() async { await recogniser?.settle() }

  func stop() {
    on = false
    close()
    queue.async {
      self.recogniser?.stop()
      self.recogniser = nil
      self.format = nil
      self.before = []
      self.early = []
      self.talking = false
      self.loud = 0
      self.quietFor = 1e9
    }
  }
}

// ── The look ─────────────────────────────────────────────────────────────

// Liquid Glass where macOS has it (26 and later), the frosted panel before.
func glass(around content: NSView, radius: CGFloat) -> NSView {
  if let Glass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
    let view = Glass.init(frame: content.frame)
    view.setValue(radius, forKey: "cornerRadius")
    view.setValue(content, forKey: "contentView")
    view.setValue(NSColor.windowBackgroundColor.withAlphaComponent(0.4), forKey: "tintColor") // words stay readable on any desktop
    return view
  }
  let view = NSVisualEffectView(frame: content.frame)
  view.material = .popover
  view.state = .active
  view.wantsLayer = true
  view.layer?.cornerRadius = radius
  view.layer?.cornerCurve = .continuous
  view.layer?.masksToBounds = true
  view.addSubview(content)
  return view
}

// Glide's pointer, the same shape as the one on screen.
final class Dart: NSView {
  private let shape = CAShapeLayer()
  var press: (NSEvent) -> Void = { _ in }
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    let size = frame.height / 16.4, path = CGMutablePath()
    for (index, point) in [(0.0, 0.0), (4.7, 16.4), (8.4, 10.6), (15.4, 9.6)].enumerated() {
      let at = CGPoint(x: point.0 * size, y: frame.height - point.1 * size)
      if index == 0 { path.move(to: at) } else { path.addLine(to: at) }
    }
    path.closeSubpath()
    shape.path = path
    shape.fillColor = yellow.cgColor
    shape.strokeColor = NSColor(white: 0.05, alpha: 1).cgColor
    shape.lineWidth = 1.6
    shape.lineJoin = .round
    layer?.masksToBounds = false
    layer?.addSublayer(shape)
    setAccessibilityLabel("Glide menu")
    setAccessibilityRole(.button)
    setAccessibilityElement(true)
  }
  required init?(coder: NSCoder) { nil }
  override func mouseDown(with event: NSEvent) { press(event) }
  // It drifts a little while there is work.
  var working = false { didSet {
    guard working != oldValue else { return }
    shape.removeAnimation(forKey: "drift")
    guard working, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    let drift = CAKeyframeAnimation(keyPath: "position")
    drift.values = [CGPoint.zero, CGPoint(x: 3, y: 1.5), CGPoint(x: 1, y: -1.5), CGPoint.zero].map { NSValue(point: $0) }
    drift.calculationMode = .cubic
    drift.duration = 2.4
    drift.repeatCount = .infinity
    shape.add(drift, forKey: "drift")
  } }
}

final class RoundButton: NSView {
  private let disc = CALayer(), image = NSImageView()
  var press: () -> Void = {}
  init(symbol: String, label: String) {
    super.init(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
    wantsLayer = true
    disc.frame = bounds
    disc.cornerRadius = 15
    layer?.addSublayer(disc)
    image.frame = bounds
    image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
    image.contentTintColor = .labelColor
    addSubview(image)
    toolTip = label
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(label)
  }
  required init?(coder: NSCoder) { nil }
  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() { effectiveAppearance.performAsCurrentDrawingAppearance { disc.backgroundColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor } }
  override func mouseDown(with event: NSEvent) { alphaValue = 0.6 }
  override func mouseUp(with event: NSEvent) { alphaValue = 1; if bounds.contains(convert(event.locationInWindow, from: nil)) { press() } }
  override func accessibilityPerformPress() -> Bool { press(); return true }
}

// The microphone. Switched on, it widens into a sound wave that follows the voice.
final class TalkButton: NSView {
  static let small: CGFloat = 30, wide: CGFloat = 64
  private let body = CALayer(), image = NSImageView(), bars = (0..<9).map { _ in CALayer() }
  private var levels = [CGFloat](repeating: 0, count: 5) // newest first; the wave runs from the middle outwards
  var press: () -> Void = {}
  var on = false { didSet { if on != oldValue { levels = levels.map { _ in 0 }; paint(animated: true) } } }
  var width: CGFloat { on ? TalkButton.wide : TalkButton.small }

  init() {
    super.init(frame: NSRect(x: 0, y: 0, width: TalkButton.wide, height: 30))
    wantsLayer = true
    body.cornerRadius = 15
    layer?.addSublayer(body)
    for bar in bars { bar.cornerRadius = 1.5; bar.backgroundColor = NSColor(white: 0.07, alpha: 1).cgColor; layer?.addSublayer(bar) }
    image.frame = NSRect(x: TalkButton.wide - 30, y: 0, width: 30, height: 30)
    image.image = NSImage(systemSymbolName: "mic", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
    image.contentTintColor = .labelColor
    addSubview(image)
    setAccessibilityElement(true)
    setAccessibilityRole(.checkBox)
    paint(animated: false)
  }
  required init?(coder: NSCoder) { nil }

  // How loud it is now, 0 to 1, about twenty times a second.
  func hear(_ level: Float) {
    guard on else { return }
    levels = [CGFloat(level)] + levels.dropLast()
    CATransaction.begin()
    CATransaction.setAnimationDuration(0.07)
    CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
    shape()
    CATransaction.commit()
  }

  private func shape() {
    for (index, bar) in bars.enumerated() {
      let away = abs(index - 4), tall = 3 + 17 * min(1, levels[away] * (1.15 - 0.13 * CGFloat(away)))
      bar.frame = NSRect(x: 12 + CGFloat(index) * 4.6, y: 15 - tall / 2, width: 3, height: tall)
    }
  }

  private func paint(animated: Bool) {
    CATransaction.begin()
    CATransaction.setAnimationDuration(animated ? 0.22 : 0)
    CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
    effectiveAppearance.performAsCurrentDrawingAppearance { body.backgroundColor = on ? yellow.cgColor : NSColor.labelColor.withAlphaComponent(0.1).cgColor }
    body.frame = NSRect(x: TalkButton.wide - width, y: 0, width: width, height: 30)
    shape()
    bars.forEach { $0.opacity = on ? 1 : 0 }
    CATransaction.commit()
    image.isHidden = on
    toolTip = on ? "Stop listening" : "Talk to Glide"
    setAccessibilityLabel(toolTip)
    setAccessibilityValue(on ? 1 : 0)
  }
  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() { paint(animated: false) }
  override func hitTest(_ point: NSPoint) -> NSView? { let at = convert(point, from: superview); return NSRect(x: TalkButton.wide - width, y: 0, width: width, height: 30).contains(at) ? self : nil }
  override func mouseDown(with event: NSEvent) { alphaValue = 0.7 }
  override func mouseUp(with event: NSEvent) { alphaValue = 1; press() }
  override func accessibilityPerformPress() -> Bool { press(); return true }
}

// A choice under a question.
final class Choice: NSView {
  var press: () -> Void = {}
  let text: String
  init(_ text: String) {
    self.text = text
    let label = NSTextField(labelWithString: text)
    label.font = .systemFont(ofSize: 14, weight: .medium)
    label.lineBreakMode = .byTruncatingTail
    label.sizeToFit()
    let wide = min(label.frame.width, 200)
    super.init(frame: NSRect(x: 0, y: 0, width: wide + 26, height: 28))
    label.frame = NSRect(x: 13, y: (28 - label.frame.height) / 2, width: wide, height: label.frame.height)
    wantsLayer = true
    layer?.cornerRadius = 14
    addSubview(label)
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(text)
  }
  required init?(coder: NSCoder) { nil }
  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() { effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor } }
  override func mouseDown(with event: NSEvent) { alphaValue = 0.6 }
  override func mouseUp(with event: NSEvent) { alphaValue = 1; if bounds.contains(convert(event.locationInWindow, from: nil)) { press() } }
  override func accessibilityPerformPress() -> Bool { press(); return true }
}

final class BarPanel: NSPanel {
  var mayType = true
  override var canBecomeKey: Bool { mayType }
  override var canBecomeMain: Bool { false }
}

final class TopView: NSView { override var isFlipped: Bool { true } }

// ── The bar ──────────────────────────────────────────────────────────────

final class Bar: NSObject, NSTextFieldDelegate {
  static let width: CGFloat = 540, height: CGFloat = 46
  private enum State { case resting, listening, running, asking, question, finished }

  private let panel = BarPanel(contentRect: NSRect(x: 0, y: 0, width: Bar.width, height: Bar.height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  private let content = TopView(frame: NSRect(x: 0, y: 0, width: Bar.width, height: Bar.height))
  private let dart = Dart(frame: NSRect(x: 18, y: 14, width: 17, height: 18))
  private let field = NSTextField(), step = NSTextField(labelWithString: ""), answer = NSTextField(wrappingLabelWithString: "")
  private let mic = TalkButton(), stop = RoundButton(symbol: "stop.fill", label: "Stop")
  private let fix = NSButton(title: "Open System Settings", target: nil, action: nil)
  private let engine = Engine(), ears = Ears()
  private let question = NSTextField(wrappingLabelWithString: ""), box = NSView()
  private var choices: [Choice] = []
  private var working: Bool { [.listening, .running, .asking, .question].contains(state) }
  private var state = State.resting { didSet { engine.busy = working; watchSilence(); arrange() } }
  private var silence: Timer?
  private static let patience = Double(ProcessInfo.processInfo.environment["GLIDE_PATIENCE"] ?? "") ?? 60 // seconds
  private var task = "", composing = false, fold: Timer?, watch: Any?, watchHere: Any?, fixURL: URL?
  private let settings = SettingsWindow()
  private let testing = ProcessInfo.processInfo.environment["GLIDE_QA"] != nil // tests: behind every window, no shortcut

  override init() {
    super.init()
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = testing ? .normal : .statusBar
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    panel.isMovableByWindowBackground = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.contentView = glass(around: content, radius: Bar.height / 2)
    panel.contentView?.autoresizingMask = [.width, .height]

    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = .systemFont(ofSize: 16)
    field.lineBreakMode = .byTruncatingHead
    field.cell?.usesSingleLineMode = true
    field.cell?.isScrollable = true
    field.delegate = self
    step.font = .systemFont(ofSize: 13)
    step.textColor = .secondaryLabelColor
    step.lineBreakMode = .byTruncatingTail
    answer.font = .systemFont(ofSize: 14)
    answer.isSelectable = false
    answer.maximumNumberOfLines = 6
    fix.bezelStyle = .rounded
    fix.target = self
    fix.action = #selector(openFix)
    question.font = .systemFont(ofSize: 16, weight: .medium)
    question.isSelectable = false
    question.maximumNumberOfLines = 4
    box.wantsLayer = true
    box.layer?.cornerRadius = 10
    for view in [dart, box, field, mic, stop, step, answer, question, fix] as [NSView] { view.wantsLayer = true; content.addSubview(view) }
    dart.press = { [weak self] event in self?.menu(event) }
    mic.press = { [weak self] in self?.toggleTalk() }
    stop.press = { [weak self] in self?.halt() }
    settings.onSave = { [weak self] in self?.engine.stop(); self?.show(typing: true); self?.askForPermissions() }
    engine.onMessage = { [weak self] message in self?.receive(message) }
    ears.onOpen = { [weak self] in self?.watchSilence(); self?.arrange() }
    ears.onVoice = { [weak self] on in self?.voice(on) }
    ears.onLevel = { [weak self] level in self?.mic.hear(level) }
    ears.onWords = { [weak self] final, guess in self?.engine.send(["type": "words", "final": final, "guess": guess]) }
    arrange()
  }

  private static func cut(_ mode: NSLineBreakMode) -> NSParagraphStyle { let style = NSMutableParagraphStyle(); style.lineBreakMode = mode; return style }

  // ── Where things are ──

  private func arrange() {
    let asking = state == .question
    dart.working = state == .running
    mic.on = ears.on
    let edge = Bar.width - 8
    mic.setFrameOrigin(NSPoint(x: edge - TalkButton.wide, y: 8))
    stop.setFrameOrigin(NSPoint(x: edge - mic.width - 36, y: 8))
    fade(stop, in: working)
    let room = (working ? edge - mic.width - 36 : edge - mic.width) - 46 - 10
    var hint = ears.on ? "Say or type what you want done" : "Type what you want done"
    if asking { hint = ears.on ? "Say or type your answer" : "Type your answer" } else if state == .listening { hint = "Listening" } else if working { hint = task }
    field.placeholderAttributedString = NSAttributedString(string: hint, attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 16), .paragraphStyle: Bar.cut(.byTruncatingTail)])
    question.isHidden = !asking
    box.isHidden = !asking
    if asking {
      // The question takes the first line, the answer goes in a box below it.
      let tall = ceil(question.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: room, height: 200)).height)
      question.frame = NSRect(x: 46, y: 13, width: room, height: tall)
      var x: CGFloat = 46, y = 13 + tall + 10
      for choice in choices {
        if x > 46 && x + choice.frame.width > Bar.width - 20 { x = 46; y += 34 }
        choice.setFrameOrigin(NSPoint(x: x, y: y))
        x += choice.frame.width + 8
      }
      if !choices.isEmpty { y += 38 }
      box.frame = NSRect(x: 40, y: y, width: Bar.width - 40 - 16, height: 36)
      box.effectiveAppearance.performAsCurrentDrawingAppearance { box.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.09).cgColor }
      field.frame = NSRect(x: 52, y: y + 7, width: Bar.width - 52 - 28, height: 22)
      step.isHidden = true
      answer.isHidden = true
      fix.isHidden = true
      grow(to: y + 36 + 14)
      return
    }
    field.frame = NSRect(x: 46, y: 12, width: room, height: 22)
    var y = Bar.height - 4
    let wide = Bar.width - 46 - 24
    step.isHidden = step.stringValue.isEmpty || state == .finished
    if !step.isHidden { step.frame = NSRect(x: 46, y: y, width: wide, height: 18); y += 22 }
    answer.isHidden = answer.stringValue.isEmpty
    if !answer.isHidden {
      let tall = min(ceil(answer.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: wide, height: 400)).height), 108)
      answer.frame = NSRect(x: 46, y: y, width: wide, height: tall)
      y += tall + 4
    }
    fix.isHidden = fixURL == nil
    if !fix.isHidden { fix.sizeToFit(); fix.setFrameOrigin(NSPoint(x: 42, y: y + 2)); y += fix.frame.height + 6 }
    grow(to: y > Bar.height ? y + 10 : Bar.height)
  }

  private func fade(_ view: NSView, in shown: Bool) {
    guard view.isHidden == shown else { return }
    view.isHidden = false
    view.alphaValue = shown ? 0 : 1
    NSAnimationContext.runAnimationGroup({ $0.duration = 0.16; view.animator().alphaValue = shown ? 1 : 0 }, completionHandler: { view.isHidden = view.alphaValue < 0.5 })
  }

  // New words slide in over the old ones.
  private func say(_ label: NSTextField, _ text: String) {
    guard label.stringValue != text else { return }
    if !label.stringValue.isEmpty && !text.isEmpty && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      let change = CATransition()
      change.type = .push
      change.subtype = .fromTop
      change.duration = 0.2
      change.timingFunction = CAMediaTimingFunction(name: .easeOut)
      label.layer?.add(change, forKey: "change")
    }
    label.stringValue = text
  }

  private func grow(to height: CGFloat) {
    guard height != panel.frame.height else { return }
    let frame = NSRect(x: panel.frame.minX, y: panel.frame.maxY - height, width: Bar.width, height: height)
    if panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      NSAnimationContext.runAnimationGroup { $0.duration = 0.24; $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1); panel.animator().setFrame(frame, display: true) }
    } else { panel.setFrame(frame, display: true) }
    content.frame = NSRect(x: 0, y: 0, width: Bar.width, height: height)
  }

  private func place() {
    let mouse = NSEvent.mouseLocation, screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    guard let area = screen?.visibleFrame else { return }
    panel.setFrameOrigin(NSPoint(x: area.midX - Bar.width / 2, y: area.maxY - 12 - panel.frame.height))
  }

  func show(typing: Bool) {
    if Settings.model.isEmpty && !testing { settings.show(); return }
    if !panel.isVisible { place() }
    if testing { panel.orderBack(nil); FileHandle.standardError.write(Data("window \(panel.windowNumber)\n".utf8)) } else {
      panel.mayType = typing
      if !panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        let home = panel.frame
        panel.alphaValue = 0
        panel.setFrameOrigin(NSPoint(x: home.minX, y: home.minY + 14))
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.26; $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1); panel.animator().alphaValue = 1; panel.animator().setFrameOrigin(home.origin) }
      } else { panel.orderFrontRegardless() }
      if typing { panel.makeKey(); panel.makeFirstResponder(field) }
    }
    if Settings.talk { talk(true) }
  }

  // The app underneath gets the keyboard back, so what Glide types lands there.
  private func giveKeysBack() {
    panel.mayType = false
    if field.currentEditor() != nil { panel.makeFirstResponder(nil) }
    guard panel.isKeyWindow else { return }
    panel.orderOut(nil)
    panel.orderFrontRegardless()
  }

  private func putAway() {
    talk(false)
    halt()
    clear()
    giveKeysBack()
    panel.orderOut(nil)
  }

  // One press opens the bar and listens. While something is being done, a press
  // only switches the microphone, so asking for a change never stops the work.
  func shortcut() {
    if Settings.model.isEmpty && !testing { settings.show(); return }
    if panel.isVisible && ears.on { working ? talk(false) : putAway(); return }
    if !working { show(typing: true) }
    talk(true)
  }

  // Opened with the shortcut, the microphone does not stay on by itself.
  private func watchSilence() {
    silence?.invalidate()
    silence = nil
    guard ears.on, !Settings.talk, !working else { return }
    silence = Timer.scheduledTimer(withTimeInterval: Bar.patience, repeats: false) { [weak self] _ in
      guard let self, self.ears.on, !Settings.talk, !self.working else { return }
      self.field.stringValue.isEmpty ? self.putAway() : self.talk(false)
    }
  }

  // ── Typing ──

  func controlTextDidChange(_ note: Notification) {
    let writing = !field.stringValue.isEmpty
    if state == .question { return }
    if state == .running || state == .asking {
      if writing != composing { composing = writing; engine.send(["type": "compose", "on": writing]) }
    } else if writing { fold?.invalidate(); engine.send(["type": "prepare"]) }
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
    switch command {
    case #selector(NSResponder.insertNewline(_:)): submit(later: false)
    case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): submit(later: true)
    case #selector(NSResponder.cancelOperation(_:)):
      if !field.stringValue.isEmpty { field.stringValue = ""; controlTextDidChange(Notification(name: NSControl.textDidChangeNotification)) } else if state == .resting || state == .finished { putAway() } else { halt() }
    default: return false
    }
    return true
  }

  private func submit(later: Bool) {
    let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    field.stringValue = ""
    composing = false
    giveKeysBack()
    engine.send(["type": "submit", "text": text, "later": later])
  }

  private func halt() { if state != .resting && state != .finished { engine.send(["type": "stop"]) } }

  private func clear() {
    fold?.invalidate()
    step.stringValue = ""
    answer.stringValue = ""
    field.stringValue = ""
    task = ""
    fixURL = nil
    if state != .resting { state = .resting } else { arrange() }
  }

  // ── Talking ──

  private func toggleTalk() { if ears.on { Settings.talk = false }; talk(!ears.on) }

  private func talk(_ on: Bool) {
    guard on != ears.on else { return }
    if !on { ears.stop(); engine.send(["type": "quiet"]); arrange(); return }
    Task { @MainActor in
      do { try await ears.start() } catch { answer.stringValue = error.localizedDescription; arrange() }
    }
  }

  private func voice(_ on: Bool) {
    if on { fold?.invalidate() }
    watchSilence()
    engine.send(["type": "voice", "on": on])
  }

  // ── What the engine says ──

  private func receive(_ message: [String: Any]) {
    let text = message["text"] as? String ?? ""
    switch message["type"] as? String ?? "" {
    case "heard":
      if !text.isEmpty { giveKeysBack() }
      let shown = NSMutableAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.labelColor, .paragraphStyle: Bar.cut(.byTruncatingHead)]) // the newest words stay in view
      let sure = min(message["sure"] as? Int ?? 0, (text as NSString).length)
      shown.addAttribute(.foregroundColor, value: NSColor.labelColor.withAlphaComponent(0.6), range: NSRange(location: sure, length: shown.length - sure))
      field.attributedStringValue = shown
      if state == .listening { say(step, "Listening") }
      if state == .finished && !text.isEmpty { step.stringValue = ""; answer.stringValue = ""; fixURL = nil; state = .resting }
    case "settle":
      Task { await ears.settle(); await MainActor.run { engine.send(["type": "settled"]) } }
    case "state": change(message, text)
    case "step": say(step, text); arrange()
    case "said": answer.stringValue = text; arrange()
    case "tasks":
      let waiting = message["waiting"] as? [String] ?? []
      if let next = waiting.first, state == .running { step.stringValue = "Next: \(next)" + (waiting.count > 1 ? ", and \(waiting.count - 1) more" : ""); arrange() }
    default: break
    }
  }

  private func change(_ message: [String: Any], _ text: String) {
    fold?.invalidate()
    switch message["state"] as? String ?? "" {
    case "listening":
      task = ""
      step.stringValue = "Listening"
      answer.stringValue = ""
      fixURL = nil
      giveKeysBack()
      state = .listening
    case "running":
      if let new = message["task"] as? String { task = new; answer.stringValue = "" }
      if let new = message["change"] as? String { say(step, "Changed: \(new)") }
      if let new = message["answer"] as? String { say(step, "You said: \(new)") }
      ask("", [])
      field.stringValue = ""
      state = .running
    case "question":
      field.stringValue = ""
      ask(text, message["choices"] as? [String] ?? [])
      state = .question
      // Nothing is typed until there is an answer, so the keyboard can come here.
      if !ears.on && !testing { panel.mayType = true; panel.makeKey(); panel.makeFirstResponder(field) }
    case "asking":
      answer.stringValue = text + "\nTab to allow, Esc to stop."
      state = .asking
    case "setup":
      state = .resting
      settings.show(text)
    default: // finished
      ask("", [])
      let done = message["outcome"] as? String == "done"
      step.stringValue = ""
      answer.stringValue = text
      fixURL = Bar.settingsPage(message["code"] as? String ?? "", text)
      composing = false
      state = .finished
      fold = Timer.scheduledTimer(withTimeInterval: done ? 7 : 20, repeats: false) { [weak self] _ in self?.clear() }
    }
    watchMouse()
  }

  private func ask(_ text: String, _ answers: [String]) {
    question.stringValue = text
    choices.forEach { $0.removeFromSuperview() }
    choices = answers.map { answer in
      let choice = Choice(answer)
      choice.press = { [weak self] in self?.giveKeysBack(); self?.engine.send(["type": "submit", "text": answer, "later": false]) }
      content.addSubview(choice)
      return choice
    }
  }

  private static func settingsPage(_ code: String, _ text: String) -> URL? {
    let page = code == "accessibility" ? "Privacy_Accessibility" : text.contains("Screen Recording") || text.contains("screen stream") ? "Privacy_ScreenCapture" : ""
    return page.isEmpty ? nil : URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)")
  }
  @objc private func openFix() { if let fixURL { NSWorkspace.shared.open(fixURL) } }

  // While Glide works, its own clicks go through the bar to what is behind.
  // The bar answers as soon as the user's hand brings the pointer to it.
  private func watchMouse() {
    if !working {
      for monitor in [watch, watchHere] { if let monitor { NSEvent.removeMonitor(monitor) } }
      watch = nil
      watchHere = nil
      panel.ignoresMouseEvents = false
      return
    }
    guard watch == nil else { return }
    panel.ignoresMouseEvents = true
    let look: (NSEvent) -> Void = { [weak self] event in
      guard let self else { return }
      let own = event.cgEvent?.getIntegerValueField(.eventSourceUserData) == agentTag
      let blocked = own || !self.panel.frame.contains(NSEvent.mouseLocation)
      if self.state == .question { self.panel.ignoresMouseEvents = !self.panel.frame.contains(NSEvent.mouseLocation); return }
      if self.panel.ignoresMouseEvents != blocked { self.panel.ignoresMouseEvents = blocked; self.panel.mayType = !blocked }
    }
    watch = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { look($0) }
    watchHere = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { look($0); return $0 }
  }

  // ── Menu ──

  private func menu(_ event: NSEvent) {
    let menu = NSMenu()
    let add = { (title: String, action: Selector, on: Bool) in let item = menu.addItem(withTitle: title, action: action, keyEquivalent: ""); item.target = self; item.state = on ? .on : .off }
    if Shortcut.works { menu.addItem(withTitle: "Talk from anywhere: \(Settings.shortcut)", action: nil, keyEquivalent: ""); menu.addItem(.separator()) }
    add("Settings…", #selector(openSettings), false)
    add("Keep the microphone on", #selector(menuTalk), ears.on && Settings.talk)
    menu.addItem(.separator())
    add("Put away", #selector(menuAway), false)
    add("Quit Glide", #selector(menuQuit), false)
    menu.popUp(positioning: nil, at: NSPoint(x: 14, y: Bar.height), in: content)
  }
  @objc private func openSettings() { settings.show() }
  @objc private func menuTalk() { Settings.talk = !(ears.on && Settings.talk); talk(Settings.talk); watchSilence() }
  @objc private func menuAway() { putAway() }
  @objc private func menuQuit() { halt(); NSApp.terminate(nil) }

  // macOS then lists Glide on both pages, ready to be switched on.
  private func askForPermissions() {
    if testing { return }
    if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
    AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
  }

  func tell(_ text: String) { answer.stringValue = text; arrange() }
  func quit() { ears.stop(); engine.stop() }
}

// ── Settings window ──────────────────────────────────────────────────────

final class SettingsWindow: NSObject, NSComboBoxDelegate {
  var onSave: () -> Void = {}
  private var window: NSWindow?
  private let model = NSComboBox(), key = NSSecureTextField(), shortcut = NSPopUpButton(), note = NSTextField(wrappingLabelWithString: ""), save = NSButton(title: "Save", target: nil, action: nil)

  func show(_ problem: String = "") {
    if window == nil { build() }
    model.stringValue = Settings.model.isEmpty ? Settings.models[0] : Settings.model
    key.stringValue = ""
    shortcut.selectItem(withTitle: Settings.shortcut)
    refresh(problem)
    NSApp.activate(ignoringOtherApps: true)
    window?.center()
    window?.makeKeyAndOrderFront(nil)
    window?.makeFirstResponder(key)
  }

  private func build() {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 240), styleMask: [.titled, .closable], backing: .buffered, defer: true)
    window.title = "Glide Settings"
    window.isReleasedWhenClosed = false
    model.addItems(withObjectValues: Settings.models)
    model.delegate = self
    model.target = self
    model.action = #selector(edited)
    note.font = .systemFont(ofSize: 12)
    note.textColor = .secondaryLabelColor
    save.keyEquivalent = "\r"
    save.target = self
    save.action = #selector(keep)
    shortcut.addItems(withTitles: Shortcut.choices.map(\.name))
    shortcut.target = self
    shortcut.action = #selector(edited)
    let label = { (text: String) in NSTextField(labelWithString: text) }
    let grid = NSGridView(views: [[label("Model"), model], [label("Key"), key], [label("Talk"), shortcut], [NSGridCell.emptyContentView, note], [NSGridCell.emptyContentView, save]])
    grid.rowSpacing = 12
    grid.columnSpacing = 10
    grid.column(at: 0).xPlacement = .trailing
    grid.rowAlignment = .firstBaseline
    grid.cell(for: save)?.xPlacement = .trailing
    grid.translatesAutoresizingMaskIntoConstraints = false
    let content = window.contentView!
    content.addSubview(grid)
    NSLayoutConstraint.activate([grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24), grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24), grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 22), grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20), model.widthAnchor.constraint(equalToConstant: 330), key.widthAnchor.constraint(equalToConstant: 330), note.widthAnchor.constraint(equalToConstant: 330)])
    self.window = window
  }

  private func refresh(_ problem: String = "") {
    let provider = Settings.provider(model.stringValue), needs = Settings.needsKey(model.stringValue)
    key.isEnabled = needs
    let kept = needs && !Settings.key(for: provider).isEmpty
    key.placeholderString = !needs ? "Not needed" : kept ? "Saved. Paste a new one to replace it" : "Paste your key"
    let press = shortcut.titleOfSelectedItem ?? "", clash = Shortcut.owner(of: press).map { "\($0) already uses \(press), so pick a different one or free it there." }
    note.stringValue = !problem.isEmpty ? problem : clash ?? "Your key stays in this Mac's keychain. Pictures of your screen go only to the model you pick here."
  }

  func comboBoxSelectionDidChange(_ note: Notification) { DispatchQueue.main.async { self.refresh() } }
  @objc private func edited() { refresh() }

  @objc private func keep() {
    let spec = model.stringValue.trimmingCharacters(in: .whitespaces), provider = Settings.provider(spec), pasted = key.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard spec.contains(":"), !spec.hasSuffix(":") else { refresh("Write the model as provider:model, for example \(Settings.models[0])."); return }
    if Settings.needsKey(spec) && pasted.isEmpty && Settings.key(for: provider).isEmpty { refresh("Paste your key for \(provider) first."); return }
    if !pasted.isEmpty { Settings.save(key: pasted, for: provider) }
    Settings.model = spec
    if let chosen = shortcut.titleOfSelectedItem { Settings.shortcut = chosen }
    Shortcut.use()
    key.stringValue = ""
    window?.orderOut(nil)
    onSave()
  }
}

// ── The shortcut ─────────────────────────────────────────────────────────

enum Shortcut {
  static let choices: [(name: String, key: Int, modifiers: Int)] = [
    ("Control+Space", kVK_Space, controlKey), ("Control+Shift+Space", kVK_Space, controlKey | shiftKey),
    ("Option+Space", kVK_Space, optionKey), ("Control+Option+G", kVK_ANSI_G, controlKey | optionKey),
  ]
  private static var held: EventHotKeyRef?, heldName = ""

  private static func register(_ name: String) -> EventHotKeyRef? {
    guard let choice = choices.first(where: { $0.name == name }) else { return nil }
    var key: EventHotKeyRef?
    RegisterEventHotKey(UInt32(choice.key), UInt32(choice.modifiers), EventHotKeyID(signature: OSType(agentTag), id: 1), GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &key)
    return key
  }

  // Who has it already, or nil. macOS itself uses Control+Space on Macs with
  // more than one keyboard language.
  static func owner(of name: String) -> String? {
    guard name != heldName, let choice = choices.first(where: { $0.name == name }) else { return nil }
    var list: Unmanaged<CFArray>?
    if CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]],
      keys.contains(where: { ($0[kHISymbolicHotKeyEnabled] as? Bool ?? false) && $0[kHISymbolicHotKeyCode] as? Int == choice.key && $0[kHISymbolicHotKeyModifiers] as? Int == choice.modifiers }) { return "macOS" }
    guard let key = register(name) else { return "Another app" }
    UnregisterEventHotKey(key)
    return nil
  }

  // The first free one is kept, so it stays the same whatever runs later.
  static func use() {
    if !choices.contains(where: { $0.name == Settings.shortcut }) { Settings.shortcut = (choices.first { owner(of: $0.name) == nil } ?? choices[0]).name }
    guard Settings.shortcut != heldName else { return }
    if let held { UnregisterEventHotKey(held) }
    held = owner(of: Settings.shortcut) == nil ? register(Settings.shortcut) : nil
    heldName = held == nil ? "" : Settings.shortcut
  }
  static var works: Bool { held != nil }
}

// ── Start ────────────────────────────────────────────────────────────────

final class Glide: NSObject, NSApplicationDelegate {
  private var bar: Bar!
  private var pressed: DispatchSourceSignal?

  func applicationDidFinishLaunching(_ note: Notification) {
    // Without a menu, copy and paste would not work in the text fields.
    let menu = NSMenu(), edit = NSMenuItem(), items = NSMenu(title: "Edit")
    for (title, action, key) in [("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a"), ("Undo", "undo:", "z")] { items.addItem(withTitle: title, action: Selector((action)), keyEquivalent: key) }
    edit.submenu = items
    menu.addItem(edit)
    NSApp.mainMenu = menu
    bar = Bar()
    if ProcessInfo.processInfo.environment["GLIDE_QA"] == nil {
      var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      InstallEventHandler(GetApplicationEventTarget(), { _, _, me in Unmanaged<Glide>.fromOpaque(me!).takeUnretainedValue().bar.shortcut(); return noErr }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), nil)
      Shortcut.use()
    } else { // tests press it with a signal
      signal(SIGUSR1, SIG_IGN)
      pressed = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
      pressed?.setEventHandler { [weak self] in self?.bar.shortcut() }
      pressed?.resume()
    }
    bar.show(typing: true)
    if pressed == nil && !Shortcut.works { bar.tell("Another app uses \(Settings.shortcut) now. You can pick a different shortcut in Settings.") }
  }
  func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { bar.show(typing: true); return false }
  func applicationWillTerminate(_ note: Notification) { bar.quit() }
}

signal(SIGPIPE, SIG_IGN)
let app = NSApplication.shared
let glide = Glide()
app.setActivationPolicy(.accessory)
app.delegate = glide
app.run()
