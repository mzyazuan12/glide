// Listening. The microphone is cut into sentences here, and each sentence gets
// a recogniser of its own that hears all of it, pauses included. The next
// recogniser is made ready while you still talk, so nothing is lost between two
// sentences. Quiet between sentences goes nowhere.
//
// macOS 26 and later: Apple's DictationTranscriber, which can be told the names
// you use. Older ones: SFSpeechRecognizer. Both work on this Mac, offline.

import AppKit
import AVFoundation
import Speech

struct Problem: LocalizedError { let text: String; init(_ text: String) { self.text = text }; var errorDescription: String? { text } }

// Hears one sentence.
protocol Recogniser: AnyObject {
  var onText: (String) -> Void { get set } // everything it heard so far, better every time
  func start(names: [String]) async throws -> AVAudioFormat
  func expect(_ names: [String]) async      // newer names, after the start
  var broken: Bool { get }                  // macOS took it back while it waited
  func feed(_ buffer: AVAudioPCMBuffer)
  func finish() async -> String            // the sentence is over: the best text for all of it
  func cancel()
}

#if SPEECH26
@available(macOS 26.0, *)
final class NewRecogniser: Recogniser {
  var onText: (String) -> Void = { _ in }
  private var analyzer: SpeechAnalyzer?
  private var sound: AsyncStream<AnalyzerInput>.Continuation?
  private var reader: Task<Void, Never>?
  private let lock = NSLock()
  private var sure = "", guess = "", lost = false
  var broken: Bool { lock.lock(); defer { lock.unlock() }; return lost }
  private var text: String { lock.lock(); defer { lock.unlock() }; return SpeechGate.join(sure, guess).trimmingCharacters(in: .whitespacesAndNewlines) }

  private func take(_ words: String, _ final: Bool) {
    lock.lock()
    if final { sure = SpeechGate.join(sure, words); guess = "" } else { guess = words }
    lock.unlock()
    onText(text)
  }

  static func locale() async -> Locale? {
    let wanted = Settings.language.isEmpty ? Locale.current : Locale(identifier: Settings.language)
    return await DictationTranscriber.supportedLocale(equivalentTo: wanted)
  }

  func start(names: [String]) async throws -> AVAudioFormat {
    guard let locale = await NewRecogniser.locale() else { throw Problem("Talking does not work in this language yet. Pick another one in Settings, or type.") }
    let ears = DictationTranscriber(locale: locale, contentHints: [.shortForm], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [])
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [ears]) { try await request.downloadAndInstall() }
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [ears]) else { throw Problem("macOS has no speech model ready yet. Try again in a minute, or type.") }
    let analyzer = SpeechAnalyzer(modules: [ears], options: .init(priority: .userInitiated, modelRetention: .lingering))
    self.analyzer = analyzer
    await expect(names)
    try await analyzer.prepareToAnalyze(in: format)
    reader = Task { [weak self] in
      do { for try await result in ears.results { self?.take(String(result.text.characters), result.isFinal) } } catch { self?.lose() }
    }
    let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
    try await analyzer.start(inputSequence: stream)
    sound = continuation
    return format
  }

  private func lose() { lock.lock(); lost = true; lock.unlock() }
  func expect(_ names: [String]) async {
    let context = AnalysisContext()
    context.contextualStrings[.general] = names
    try? await analyzer?.setContext(context)
  }

  // Whether the words for this language are on this Mac already.
  static func installed() async -> Bool {
    guard let locale = await locale() else { return false }
    let ears = DictationTranscriber(locale: locale, contentHints: [.shortForm], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [])
    do { if case .some = try await AssetInventory.assetInstallationRequest(supporting: [ears]) { return false } } catch { return false }
    return true
  }

  func feed(_ buffer: AVAudioPCMBuffer) { sound?.yield(AnalyzerInput(buffer: buffer)) }

  func finish() async -> String {
    sound?.finish()
    sound = nil
    try? await analyzer?.finalizeAndFinishThroughEndOfInput()
    await reader?.value
    return text
  }

  func cancel() {
    sound?.finish()
    sound = nil
    let analyzer = analyzer
    self.analyzer = nil
    reader?.cancel()
    Task { await analyzer?.cancelAndFinishNow() }
  }
}
#endif

final class OldRecogniser: Recogniser {
  var onText: (String) -> Void = { _ in }
  private let recogniser = SFSpeechRecognizer(locale: Settings.language.isEmpty ? Locale.current : Locale(identifier: Settings.language)) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var newest = "", over = false, done: CheckedContinuation<Void, Never>?

  func start(names: [String]) async throws -> AVAudioFormat {
    var status = SFSpeechRecognizer.authorizationStatus()
    if status == .notDetermined {
      status = await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0) } }
    }
    guard status == .authorized else { throw Problem("Turn on Speech Recognition for Glide in System Settings, Privacy & Security.") }
    guard let recogniser, recogniser.isAvailable, recogniser.supportsOnDeviceRecognition else { throw Problem("Talking does not work in this language yet. Pick another one in Settings, or type.") }
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.requiresOnDeviceRecognition = true
    request.addsPunctuation = true
    request.taskHint = .dictation
    request.contextualStrings = Array(names.prefix(100))
    self.request = request
    task = recogniser.recognitionTask(with: request) { [weak self] result, error in
      DispatchQueue.main.async {
        guard let self else { return }
        if let result { self.newest = result.bestTranscription.formattedString; self.onText(self.newest) }
        if error != nil || result?.isFinal == true { self.end() }
      }
    }
    return AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
  }

  func expect(_ names: [String]) async {}
  var broken: Bool { false }
  private func end() { over = true; done?.resume(); done = nil }
  func feed(_ buffer: AVAudioPCMBuffer) { request?.append(buffer) }

  @MainActor func finish() async -> String {
    request?.endAudio()
    if !over {
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.end() }
      await withCheckedContinuation { done = $0 }
    }
    task?.cancel()
    return newest
  }
  func cancel() { task?.cancel(); request?.endAudio(); request = nil; task = nil }
}

extension Notification.Name { static let languageChanged = Notification.Name("glide.language") }

final class Ears {
  var onOpen: () -> Void = {}
  var onVoice: (Bool) -> Void = { _ in }
  var onLevel: (Float) -> Void = { _ in }
  var onText: (String) -> Void = { _ in } // the sentence so far
  private(set) var on = false
  private var engine: AVAudioEngine?
  private var change: NSObjectProtocol?
  private let queue = DispatchQueue(label: "glide.ears")

  // Everything below belongs to the queue.
  private var now: Recogniser?                 // hears this sentence
  private var next: Recogniser?                // ready for the one after it
  private var making = false
  private var spare: Spare?                    // ready before anybody asks: making one takes a second or two
  private var sparing = false
  private var trial: [AVAudioPCMBuffer]?       // what the spare one was given, should it turn out to be dead
  private struct Spare { let one: Recogniser, format: AVAudioFormat, language: String }
  private var format: AVAudioFormat?
  private var converter: AVAudioConverter?
  private var waiting: [AVAudioPCMBuffer] = [] // sound from before a recogniser was ready
  private var before: [AVAudioPCMBuffer] = []  // the last bit of quiet, so the first sound of a word is not missed
  private var sentence = false                 // between its first sound and the end that settle() marks
  private var gate = SpeechGate()
  private var kept: [Int16] = [], keptRate = 16000 // this sentence, for a speech service
  private var muted = false
  private var round = 0                        // changes when the microphone is switched off

  var onTrouble: (String) -> Void = { _ in }

  // While Glide itself talks, nothing is heard.
  func mute(_ on: Bool) {
    queue.async {
      self.muted = on
      if on {
        if self.gate.talking { DispatchQueue.main.async { self.onVoice(false) } }
        self.gate = SpeechGate()
      }
    }
  }

  private static func ask(_ service: String, _ sound: Data?, _ names: [String]) async -> Result<String, Error>? {
    guard let sound else { return nil }
    do { return .success(try await Hearing.words(service, sound, names: names, within: 3)) } catch { return .failure(error) }
  }

  // What it can listen to, as identifiers like en_GB.
  static func languages() async -> [String] {
    var all = SFSpeechRecognizer.supportedLocales()
    #if SPEECH26
    if #available(macOS 26.0, *) { all = Set(await DictationTranscriber.supportedLocales) }
    #endif
    return all.map(\.identifier).sorted { (Locale.current.localizedString(forIdentifier: $0) ?? $0) < (Locale.current.localizedString(forIdentifier: $1) ?? $1) }
  }

  // Automatic listening must never prompt for access after an update.
  static var canResume: Bool {
    guard Access.microphoneAllowed else { return false }
    #if SPEECH26
    if #available(macOS 26.0, *) { return true }
    #endif
    return SFSpeechRecognizer.authorizationStatus() == .authorized
  }

  private func makeRecogniser() -> Recogniser {
    #if SPEECH26
    if #available(macOS 26.0, *) { return NewRecogniser() }
    #endif
    return OldRecogniser()
  }

  // Starting and stopping happen on the main thread. `wanted` changes with every
  // start and stop, so a stop while macOS still asks for the microphone wins.
  private(set) var starting = false
  private(set) var wanted = 0

  @MainActor func start() async throws {
    if on || starting { return }
    starting = true
    defer { starting = false }
    wanted += 1
    let mine = wanted
    let file = ProcessInfo.processInfo.environment["GLIDE_SOUND_FILE"] // tests: a recording instead of the microphone
    if file == nil && testing != nil { throw Problem("Tests never open the microphone.") }
    if file == nil {
      let status = AVCaptureDevice.authorizationStatus(for: .audio)
      let allowed = status == .notDetermined ? await AVCaptureDevice.requestAccess(for: .audio) : status == .authorized
      guard allowed else { throw Problem("Turn on the Microphone for Glide in System Settings, Privacy & Security.") }
    }
    guard mine == wanted else { return } // switched off meanwhile
    // The microphone opens first: what is said while the recogniser wakes up is kept.
    on = true
    if let file { play(file) } else { do { try open() } catch { stop(); throw Problem("The microphone could not be opened.") } }
    onOpen()
    do { try await prepare() } catch { if mine == wanted { stop() }; throw error }
  }

  // One recogniser ahead.
  private func prepare() async throws {
    let (go, mine) = queue.sync { () -> (Bool, Int) in let go = !making && next == nil; if go { making = true }; return (go, round) }
    guard go else { return }
    if let ready = queue.sync(execute: { () -> Spare? in
      guard let ready = spare else { return nil }
      spare = nil
      guard now == nil, on, mine == round, ready.language == Settings.language, !ready.one.broken else { ready.one.cancel(); return nil }
      making = false
      format = ready.format
      trial = []
      take(ready.one)
      let early = waiting
      waiting = []
      early.forEach { convert($0) }
      return ready
    }) {
      let seen = await Names.now()
      await ready.one.expect(await MainActor.run { Words.shared.hints(seen) })
      return
    }
    let seen = await Names.now(), names = await MainActor.run { Words.shared.hints(seen) } // the word list belongs to the main thread
    let one = makeRecogniser()
    do {
      let format = try await one.start(names: names)
      let again = queue.sync { () -> Bool in
        making = false
        guard on, mine == round else { one.cancel(); return on } // switched off and on meanwhile: make one for now
        self.format = format
        if now == nil { take(one) } else { next = one }
        let early = waiting
        waiting = []
        early.forEach { convert($0) }
        return false
      }
      if again { try await prepare() }
    } catch { queue.sync { making = false }; throw error }
  }

  // Keeps one ready, so the first word is heard at once. It listens to nothing
  // until somebody asks for it, and holds a few megabytes.
  func getReady(fresh: Bool = false) {
    #if SPEECH26
    guard #available(macOS 26.0, *), !leaving, Ears.canResume || ProcessInfo.processInfo.environment["GLIDE_SOUND_FILE"] != nil else { return }
    let go = queue.sync { () -> Bool in
      if let old = spare, fresh || old.one.broken || old.language != Settings.language { old.one.cancel(); spare = nil }
      guard spare == nil, !sparing else { return false }
      sparing = true
      return true
    }
    guard go else { return }
    Task {
      let one = NewRecogniser(), language = Settings.language
      let format = await NewRecogniser.installed() ? try? await one.start(names: await MainActor.run { Words.shared.hints([]) }) : nil
      queue.sync { sparing = false; if let format, spare == nil { spare = Spare(one: one, format: format, language: language) } else { one.cancel() } }
    }
    #endif
  }

  private func take(_ one: Recogniser) {
    now = one
    defer {
      held.forEach { one.feed($0) }
      held.removeAll()
    }
    one.onText = { [weak self, weak one] text in
      DispatchQueue.main.async { if let self, let one, self.queue.sync(execute: { self.now === one }) { self.onText(text) } }
    }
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
      guard self.on else { return }
      if self.format != nil { self.convert(buffer) } else { self.waiting.append(buffer); if self.waiting.count > 600 { self.waiting.removeFirst() } } // 30 s at most
    }
  }

  private func convert(_ buffer: AVAudioPCMBuffer) {
    guard let format else { return }
    if converter?.inputFormat != buffer.format || converter?.outputFormat != format { converter = AVAudioConverter(from: buffer.format, to: format) }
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
    if muted { return }
    let wasTalking = gate.talking
    gate.hear(level, seconds: seconds)
    let talking = gate.talking
    if talking != wasTalking { DispatchQueue.main.async { self.onVoice(talking) } }
    if talking && !sentence {
      sentence = true
      before.forEach { pass($0) }
      before = []
      Task { try? await prepare() } // the recogniser for the sentence after this one
    }
    if sentence { pass(buffer) } else {
      before.append(buffer)
      if before.count > 14 { before.removeFirst() }
    }
    let shown = pow(max(0, min(1, (level - max(gate.floorLevel + 5, -50)) / 34)), 1.5)
    DispatchQueue.main.async { self.onLevel(shown) }
  }

  private var held: [AVAudioPCMBuffer] = [] // converted sound that has no recogniser yet
  private func pass(_ buffer: AVAudioPCMBuffer) {
    if !Settings.hearing.isEmpty, kept.count < 60 * keptRate {
      let count = Int(buffer.frameLength), step = buffer.stride
      keptRate = Int(buffer.format.sampleRate)
      if let data = buffer.int16ChannelData?[0] { for index in 0..<count { kept.append(data[index * step]) } } else if let data = buffer.floatChannelData?[0] { for index in 0..<count { kept.append(Int16(max(-1, min(1, data[index * step])) * 32767)) } }
    }
    if now == nil, let one = next { next = nil; take(one) }
    guard let now else { held.append(buffer); if held.count > 400 { held.removeFirst() }; return }
    if trial != nil { trial!.append(buffer) }
    now.feed(buffer)
  }

  // The sentence is over. Its best text, and the ears are free for the next one.
  @MainActor func settle() async -> String {
    let mine = wanted
    // A short second sentence can end before its recogniser is ready.
    // Give it its queued buffers before detaching the sentence.
    for _ in 0..<50 {
      guard mine == wanted, on else { return "" }
      guard queue.sync(execute: { sentence && now == nil && making }) else { break }
      try? await Task.sleep(nanoseconds: 20_000_000)
    }
    guard mine == wanted, on else { return "" }
    let service = Settings.hearing
    let (done, sound, again) = queue.sync { () -> (Recogniser?, Data?, [AVAudioPCMBuffer]) in
      let again = trial ?? []
      guard sentence else { return (nil, nil, []) }
      trial = nil
      sentence = false
      let sound = service.isEmpty || kept.isEmpty ? nil : Hearing.wav(kept, rate: keptRate)
      kept = []
      let done = now
      if done == nil { held.removeAll() }
      now = nil
      if let one = next { next = nil; take(one) }
      return (done, sound, again)
    }
    guard let done else { return "" }
    let names = sound == nil ? [] : Words.shared.hints([])
    async let better: Result<String, Error>? = Ears.ask(service, sound, names)
    var text = await done.finish()
    guard mine == wanted, on else { return "" }
    // The one that waited heard nothing: a new one listens to the same sound.
    if text.isEmpty, again.count > 12 {
      let one = makeRecogniser()
      if (try? await one.start(names: Words.shared.hints([]))) != nil { again.forEach { one.feed($0) }; text = await one.finish() }
      guard mine == wanted, on else { return "" }
    }
    Task { try? await prepare() }
    guard !text.isEmpty else { return "" } // a noise, whatever the service makes of it
    switch await better {
    case .success(let words)?: return words.isEmpty ? text : words
    case .failure(let error)?: await MainActor.run { onTrouble("\(error.localizedDescription) This Mac's own words were used.") }; return text
    case nil: return text
    }
  }

  private var leaving = false
  func close(for good: Bool) {
    leaving = good
    stop()
    queue.async { self.spare?.one.cancel(); self.spare = nil }
  }

  func stop() {
    wanted += 1
    on = false
    close()
    queue.async {
      self.round += 1
      self.now?.cancel()
      // The one for the next sentence has heard nothing yet: it waits for the next time.
      if let next = self.next, let format = self.format, self.spare == nil, !next.broken { self.spare = Spare(one: next, format: format, language: Settings.language) } else { self.next?.cancel() }
      self.trial = nil
      self.now = nil
      self.next = nil
      self.format = nil
      self.before = []
      self.waiting = []
      self.kept = []
      self.held = []
      self.sentence = false
      self.gate = SpeechGate()
      self.converter = nil
      self.muted = false
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in if let self, !self.on, !self.leaving { self.getReady() } }
  }
}

// ── Names somebody may say now ───────────────────────────────────────────

enum Names {
  private static let lock = NSLock()
  private static var found: [Name] = []
  private static var apps: [Name] { get { lock.lock(); defer { lock.unlock() }; return found } set { lock.lock(); found = newValue; lock.unlock() } }

  // The apps on this Mac, and names in the window in front. Looking takes a
  // quarter of a second at most, and what it finds goes to the recogniser only.
  static func now() async -> [Name] {
    let texts = await withCheckedContinuation { done in
      DispatchQueue.global(qos: .userInitiated).async {
        if apps.isEmpty { apps = installed() }
        done.resume(returning: onScreen(within: 0.25))
      }
    }
    return await MainActor.run { pick(texts) } + apps // the spell checker is only safe on the main thread
  }

  private static func installed() -> [Name] {
    var names = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
    for folder in ["/Applications", "/System/Applications", "/Applications/Utilities", NSHomeDirectory() + "/Applications"] {
      names += ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
    }
    return NSOrderedSet(array: names + ["Glide"]).array.compactMap { $0 as? String }.filter { $0.count > 2 && $0.count < 40 }.map { Name(text: $0, kind: .app) }
  }

  static var known: [Name] { apps }

  private static func onScreen(within seconds: Double) -> [String] {
    guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return [] }
    let until = Date().addingTimeInterval(seconds), top = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(top, 0.1)
    func value(_ element: AXUIElement, _ name: String) -> AnyObject? { var found: AnyObject?; return AXUIElementCopyAttributeValue(element, name as CFString, &found) == .success ? found : nil }
    guard let window = value(top, kAXFocusedWindowAttribute) ?? value(top, kAXMainWindowAttribute) else { return [] }
    var texts: [String] = [], line = [window as! AXUIElement], seen = 0
    while !line.isEmpty, seen < 400, Date() < until {
      let element = line.removeFirst()
      seen += 1
      let role = value(element, kAXRoleAttribute) as? String ?? ""
      if role == "AXSecureTextField" || role == "AXMenuBar" { continue }
      for name in [kAXTitleAttribute, kAXDescriptionAttribute] + (role == "AXStaticText" ? [kAXValueAttribute] : []) { if let text = value(element, name) as? String, text.count < 200 { texts.append(text) } }
      line += (value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(60)
    }
    return texts
  }

  // Words that look like names: written in an unusual way, or not in the
  // dictionary and with a capital letter.
  static func pick(_ texts: [String]) -> [Name] {
    var names: [String] = []
    for text in texts {
      for word in text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init) where word.count > 3 && word.count < 24 && word.first!.isLetter {
        let odd = word.dropFirst().contains(where: \.isUppercase) && word.contains(where: \.isLowercase)
        if odd || (word.first!.isUppercase && word.dropFirst().contains(where: \.isLowercase) && !Words.ordinary(word)) { names.append(word) }
      }
      if names.count > 120 { break }
    }
    return NSOrderedSet(array: names).array.compactMap { $0 as? String }.prefix(40).map { Name(text: $0, kind: .screen) }
  }
}
