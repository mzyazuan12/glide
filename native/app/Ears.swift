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
    let ears = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: []) // the hint for short sentences makes no difference that could be measuredr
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
    kind = format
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
    let ears = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [])
    do { if case .some = try await AssetInventory.assetInstallationRequest(supporting: [ears]) { return false } } catch { return false }
    return true
  }

  // Sound of another kind would end the app: macOS allows no mistakes here.
  private var kind: AVAudioFormat?
  func feed(_ buffer: AVAudioPCMBuffer) { if buffer.format == kind { sound?.yield(AnalyzerInput(buffer: buffer)) } }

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
  var onLost: () -> Void = {} // the microphone went away and no other one came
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
  private var said: [AVAudioPCMBuffer] = []    // all of this sentence, should its recogniser turn out to be dead
  private var voiced = 0.0, worded = false     // how long somebody has talked in it, and whether any words came
  private var replaced = false                 // its recogniser was changed once
  private var lastSound = Date(), zero = 0.0   // when the microphone last gave anything, and for how long that was nothing at all
  private var nextAt = Date(), tryAt = Date.distantPast, tries = 0
  private struct Spare { let one: Recogniser, format: AVAudioFormat, language: String }
  private var format: AVAudioFormat?
  private var converter: AVAudioConverter?
  private var waiting: [AVAudioPCMBuffer] = [] // sound from before a recogniser was ready
  private var passage = Passage<AVAudioPCMBuffer>()
  private var sentence = false                 // between its first sound and the end that settle() marks
  private var gate = SpeechGate()
  private var kept: [Int16] = [], keptRate = 16000 // this sentence, for a speech service
  private var muted = false
  private var round = 0                        // changes when the microphone is switched off

  var onTrouble: (String) -> Void = { _ in }
  var onDead: () -> Void = {} // the microphone is open, and gives nothing but zeros

  // ── Not the video's voice ──
  // Always on, it would answer every film. What comes from this Mac's own speakers counts
  // as silence, so somebody can also talk to Glide while a video goes on.
  var guarded = false { didSet { if guarded != oldValue { if guarded { lookForSound() } else { sound(false) } } } }
  // Something plays, and it is not clear yet whether the microphone hears it, or macOS does not
  // let Glide hear it: then the model is told so.
  private(set) var unsure = false
  private let speakers = Speakers(), looks = DispatchQueue(label: "glide.sound", qos: .utility)
  private var plays = false                    // another app has its sound on
  private var filter = false, echo = Echo(), steps = 0 // on the queue; steps: how long this sentence is, in twentieths of a second
  private var looking = false
  private func lookForSound() {
    guard guarded, !looking else { return }
    looking = true
    looks.async {
      let plays = testing == nil ? Speakers.others : self.speakers.testing
      DispatchQueue.main.async { self.looking = false; self.sound(plays && self.guarded) }
    }
  }
  private func sound(_ on: Bool) {
    if on || plays { speakers.listen(on) } // again and again: macOS may have ended it, after sleep or with another display
    if on != plays {
      plays = on
      queue.async { self.filter = on; self.echo.pause() }
    }
    unsure = on && (speakers.runs ? speakers.loud && !queue.sync { echo.known } : true)
  }
  private func compare(_ buffer: AVAudioPCMBuffer) { // on the queue
    let all = Ears.levels(buffer), now = Date()
    for (index, level) in all.enumerated() {
      let was = echo.here
      echo.hear(level, speakers.levels(before: now.addingTimeInterval(-0.05 * Double(all.count - 1 - index)), 6))
      steps += 1
      if echo.here != was { journal(echo.here ? "ears: that is this Mac's own sound (\(Int(echo.gain ?? 0)) dB)" : "ears: somebody talks") }
    }
  }
  private var video: Bool { filter && steps > 0 && echo.share(steps) > 0.6 } // most of this sentence

  // ── Looking after it ──
  // A microphone can fall silent without a word: after sleep, when headphones come or
  // go, when another app takes it over. A recogniser can stop answering. Nobody should
  // talk to a notch that only looks awake, so once a second it is checked and put right.
  private var beat: Timer?, woke: NSObjectProtocol?, toldDead = false
  private func lookAfter(_ on: Bool) {
    beat?.invalidate()
    beat = nil
    if let woke { NSWorkspace.shared.notificationCenter.removeObserver(woke) }
    woke = nil
    guard on else { return }
    toldDead = false
    queue.async { self.lastSound = Date(); self.zero = 0 }
    beat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.check() }
    beat?.tolerance = 0.2
    woke = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
      guard let self, self.on else { return }
      journal("ears: the Mac woke up, opening the microphone again")
      self.again()
    }
  }
  private func again() { close(); queue.async { self.lastSound = Date() }; reopen(6) }
  private func check() {
    guard on else { return }
    let (still, dead, deaf, none) = queue.sync { () -> (Double, Bool, Bool, Bool) in
      if let one = next, one.broken || sentence == false && Date().timeIntervalSince(nextAt) > 1200 { one.cancel(); next = nil } // it has waited too long, or macOS took it back
      let none = format != nil && now == nil && next == nil && !making && Date() > tryAt
      return (Date().timeIntervalSince(lastSound), zero > 6, sentence && voiced > 2.5 && !worded && !replaced && now != nil, none)
    }
    if still > 2.5 || engine.map({ !$0.isRunning }) == true {
      journal("ears: no sound for \(Int(still * 1000)) ms, opening the microphone again")
      again()
    }
    if dead && !toldDead { toldDead = true; journal("ears: the microphone gives only silence"); onDead() }
    if deaf { replace() }
    if none { Task { await keepReady() } }
    lookForSound()
  }
  // Somebody has talked for a while and not one word came: another recogniser hears the same again.
  private func replace() {
    queue.async {
      guard self.sentence, let old = self.now else { return }
      journal("ears: a recogniser did not answer, taking another one")
      self.replaced = true
      old.cancel()
      self.now = nil
      self.held = self.said
      if let one = self.next, !one.broken { self.next = nil; self.take(one) } else { self.next?.cancel(); self.next = nil }
      Task { await self.keepReady() }
    }
  }
  // One ready for the next sentence, whatever it takes.
  private func keepReady() async {
    do { try await prepare(); queue.sync { tries = 0 } } catch {
      let first = queue.sync { () -> Bool in tries += 1; tryAt = Date().addingTimeInterval(min(10, 0.5 * pow(2, Double(tries)))); return tries == 3 }
      journal("ears: no recogniser (\((error as NSError).domain) \((error as NSError).code)), trying again")
      if first { await MainActor.run { onTrouble("macOS's speech recogniser does not answer. Glide keeps trying.") } }
    }
  }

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
    if QuickEars.shared.usable { return QuickRecogniser() }
    #if SPEECH26
    if #available(macOS 26.0, *) { return NewRecogniser() }
    #endif
    return OldRecogniser()
  }

  // Starting and stopping happen on the main thread. `wanted` changes with every
  // start and stop, so a stop while macOS still asks for the microphone wins.
  // For the log: when what happened, counted from the start.
  private var begun = Date(), noted: Set<String> = []
  private func note(_ what: String) {
    let ms = Int(Date().timeIntervalSince(begun) * 1000)
    queue.async { if self.noted.insert(what).inserted { journal("ears: \(what) after \(ms) ms") } }
  }
  private(set) var starting = false
  private(set) var wanted = 0

  // The key is down, and nobody knows yet whether it will be held. People talk at
  // once, so the microphone opens now; start() takes over what it has heard. When
  // the key meant something else, that is thrown away.
  private var ahead = false
  private var aheads = 0
  func listenAhead() {
    let file = ProcessInfo.processInfo.environment["GLIDE_SOUND_FILE"]
    guard !on, !starting, !ahead, file != nil || testing == nil && Access.microphoneAllowed else { return }
    begun = Date()
    queue.async { self.noted = [] }
    ahead = true
    aheads += 1
    let mine = aheads
    if let file { play(file) } else { do { try open() } catch { forgetAhead(); return } }
    QuickEars.shared.open()
    note("microphone open")
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in if let self, self.aheads == mine { self.forgetAhead() } }
  }
  func forgetAhead() {
    guard ahead else { return }
    ahead = false
    close()
    queue.async { if !self.on { self.waiting = [] } }
  }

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
    if !ahead { begun = Date(); queue.async { self.noted = [] } }
    // The microphone opens first: what is said while the recogniser wakes up is kept.
    on = true
    if ahead { ahead = false } else if let file { play(file) } else { do { try open() } catch { stop(); throw Problem("The microphone could not be opened.") } }
    note("microphone open")
    if !Settings.open { QuickEars.shared.open() } // somebody pressed the key and is about to talk
    lookAfter(true)
    onOpen()
    do { try await prepare() } catch { if mine == wanted { stop() }; throw error }
  }

  // One recogniser ahead.
  private func prepare() async throws {
    let (go, mine) = queue.sync { () -> (Bool, Int) in let go = !making && next == nil; if go { making = true }; return (go, round) }
    guard go else { return }
    if let ready = queue.sync(execute: { () -> Spare? in
      guard let ready = spare, !QuickEars.shared.usable else { return nil }
      spare = nil
      guard now == nil, on, mine == round, ready.language == Settings.language, !ready.one.broken else { ready.one.cancel(); return nil }
      making = false
      format = ready.format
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
    let other = queue.sync { () -> Recogniser? in self.seen = seen; return mate?.one ?? spare?.one }
    await other?.expect(names)
    let one = makeRecogniser()
    do {
      let format = try await one.start(names: names)
      let again = queue.sync { () -> Bool in
        making = false
        guard on, mine == round else { one.cancel(); return on } // switched off and on meanwhile: make one for now
        if !(one is QuickRecogniser) || self.format?.sampleRate != 16000 { self.format = format } // that one takes what there is
        if now == nil && (sentence || !held.isEmpty) { take(one) } else if now == nil && next == nil { take(one) } else { next?.cancel(); next = one; nextAt = Date() }
        let early = waiting
        waiting = []
        early.forEach { convert($0) }
        return false
      }
      if again { try await prepare() }
    } catch { queue.sync { making = false }; throw error }
  }

  private static func names(_ seen: [Name]) async -> [String] { await MainActor.run { Words.shared.hints(seen) } }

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
      let format = await NewRecogniser.installed() ? try? await one.start(names: await Ears.names(queue.sync { seen })) : nil
      queue.sync { sparing = false; if let format, spare == nil { spare = Spare(one: one, format: format, language: language) } else { one.cancel() } }
    }
    #endif
  }

  private func take(_ one: Recogniser) {
    now = one
    lead = Ahead()
    defer {
      held.forEach { one.feed($0) }
      held.removeAll()
    }
    show(one, first: true)
  }
  // Both write down the same sentence while it goes on. The quick one is shown, unless it falls behind:
  // on a busy Mac it can stand still for seconds, and then all its words came at once.
  private func show(_ one: Recogniser, first: Bool) {
    one.onText = { [weak self, weak one] text in
      self?.note("words from the recogniser")
      self?.queue.async {
        guard let self, let one, !text.isEmpty, first ? self.now === one : self.mate?.one === one else { return }
        self.worded = true
        guard let words = self.lead.hear(text, first: first), !self.video else { return }
        DispatchQueue.main.async { if self.queue.sync(execute: { first ? self.now === one : self.mate?.one === one }) { self.onText(words) } }
      }
    }
  }

  private func open() throws {
    let engine = AVAudioEngine(), input = engine.inputNode, from = input.outputFormat(forBus: 0)
    guard from.sampleRate > 0 else { throw Problem("") }
    input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(from.sampleRate * 0.05), format: from) { [weak self] buffer, _ in self?.take(buffer) }
    engine.prepare()
    try engine.start()
    self.engine = engine
    queue.async { self.echo = Echo() } // another microphone or other speakers: nothing is known of them
    // Another microphone was plugged in or picked.
    change = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
      guard let self, self.on || self.ahead else { return }
      self.close()
      self.reopen(4)
    }
  }

  // The new one may need a moment. If none comes, nobody should think it still listens.
  private func reopen(_ left: Int) {
    if let file = ProcessInfo.processInfo.environment["GLIDE_SOUND_FILE"] { play(file); return }
    do { try open() } catch {
      close()
      guard left > 0 else { onLost(); return }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in if let self, self.on || self.ahead, self.engine == nil { self.reopen(left - 1) } }
    }
  }

  private func close() {
    if let change { NotificationCenter.default.removeObserver(change) }
    change = nil
    engine?.inputNode.removeTap(onBus: 0)
    engine?.stop()
    engine = nil
  }

  private var recording: AVAudioFile?, playing = 0
  private func play(_ path: String) {
    guard let file = recording ?? (try? AVAudioFile(forReading: URL(fileURLWithPath: path))) else { return }
    recording = file
    let theirs = ProcessInfo.processInfo.environment["GLIDE_SPEAKER_FILE"].flatMap { try? AVAudioFile(forReading: URL(fileURLWithPath: $0)) } // and what the speakers play meanwhile
    playing += 1
    let mine = playing, stall = (ProcessInfo.processInfo.environment["GLIDE_SOUND_STALLS"] ?? "").split(separator: ",").compactMap { Double($0) }
    let size = AVAudioFrameCount(file.processingFormat.sampleRate * 0.05)
    let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "glide.recording"))
    timer.schedule(deadline: .now(), repeating: 0.05)
    timer.setEventHandler { [weak self] in
      guard let self, self.on || self.ahead, self.playing == mine, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: size) else { timer.cancel(); return }
      if let at = stall.first(where: { abs(Double(file.framePosition) / file.processingFormat.sampleRate - $0) < 0.05 }) { file.framePosition += AVAudioFramePosition(size) * 2; journal("ears: test, the microphone falls silent at \(at) s"); timer.cancel(); return }
      if file.framePosition < file.length { try? file.read(into: buffer, frameCount: size) } else {
        buffer.frameLength = size // then silence, like a quiet room
        for channel in 0..<Int(buffer.format.channelCount) { for index in 0..<Int(size) { buffer.floatChannelData![channel][index] = Float.random(in: -0.0008...0.0008) } }
      }
      if let theirs, let same = AVAudioPCMBuffer(pcmFormat: theirs.processingFormat, frameCapacity: size) { theirs.framePosition = min(theirs.length, file.framePosition); try? theirs.read(into: same, frameCount: size); self.speakers.test(same.frameLength > 0 ? Ears.level(same) : -90) }
      self.take(buffer)
    }
    timer.resume()
  }

  private func take(_ buffer: AVAudioPCMBuffer) {
    guard buffer.frameLength > 0 else { return }
    note("first sound")
    queue.async {
      self.lastSound = Date()
      guard self.on || self.ahead else { return }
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
    if filter { compare(buffer) }
    hear(ready, level: Ears.level(buffer), seconds: Double(ready.frameLength) / format.sampleRate)
  }

  private static func level(_ buffer: AVAudioPCMBuffer) -> Float { level(buffer, 0..<Int(buffer.frameLength)) }
  private static func level(_ buffer: AVAudioPCMBuffer, _ part: Range<Int>) -> Float {
    guard let data = buffer.floatChannelData?[0], !part.isEmpty else { return -90 }
    var sum: Float = 0
    for index in part { sum += data[index * buffer.stride] * data[index * buffer.stride] }
    return 10 * log10(sum / Float(part.count) + 1e-9)
  }
  // In steps of a twentieth of a second. The microphone gives a tenth at once.
  private static func levels(_ buffer: AVAudioPCMBuffer) -> [Float] {
    let all = Int(buffer.frameLength), count = max(1, Int((Double(all) / buffer.format.sampleRate * 20).rounded()))
    return (0..<count).map { level(buffer, (all * $0 / count)..<(all * ($0 + 1) / count)) }
  }

  private func hear(_ buffer: AVAudioPCMBuffer, level: Float, seconds: Double) {
    zero = level < -88 ? zero + seconds : 0
    if muted { return }
    let wasTalking = gate.talking
    gate.hear(filter && echo.here ? min(level, gate.floorLevel) : level, seconds: seconds)
    let talking = gate.talking
    if talking && !wasTalking { note("a voice") }
    if talking != wasTalking { DispatchQueue.main.async { if talking { self.lookForSound() }; self.onVoice(talking) } } // maybe a video has begun just now
    if talking { voiced += seconds }
    if talking && !sentence {
      sentence = true
      voiced = seconds
      steps = 14
      worded = false
      replaced = false
      said = []
      // The recogniser for the sentence after this one, once the first words are through.
      let mine = round
      DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) { [weak self] in
        guard let self, self.queue.sync(execute: { self.on && self.round == mine }) else { return }
        Task { await self.keepReady() }
      }
    }
    for (sound, silent) in passage.take(buffer, seconds, talking: sentence, theirs: filter && echo.here) {
      if silent { for part in UnsafeMutableAudioBufferListPointer(sound.mutableAudioBufferList) { if let data = part.mData { memset(data, 0, Int(part.mDataByteSize)) } } }
      pass(sound)
    }
    let shown = pow(max(0, min(1, (level - max(gate.floorLevel + 5, -50)) / 34)), 1.5)
    DispatchQueue.main.async { self.onLevel(shown) }
  }

  private var held: [AVAudioPCMBuffer] = [] // converted sound that has no recogniser yet
  private var lead = Ahead()
  private func pass(_ buffer: AVAudioPCMBuffer) {
    if !Settings.hearing.isEmpty, kept.count < 60 * keptRate {
      let count = Int(buffer.frameLength), step = buffer.stride
      keptRate = Int(buffer.format.sampleRate)
      if let data = buffer.int16ChannelData?[0] { for index in 0..<count { kept.append(data[index * step]) } } else if let data = buffer.floatChannelData?[0] { for index in 0..<count { kept.append(Int16(max(-1, min(1, data[index * step])) * 32767)) } }
    }
    if said.count < 700 { said.append(buffer) }
    if now?.broken == true, !worded { now?.cancel(); now = nil; held = said.dropLast() } // macOS took it back while it waited
    if now == nil, let one = next { next = nil; if one.broken { one.cancel() } else { take(one) } }
    guard let now else { held.append(buffer); if held.count > 700 { held.removeFirst() }; return }
    now.feed(buffer)
    if mate == nil, said.count < 12 { joinIn(); if let mate { said.dropLast().compactMap { Ears.as(mate.format, $0) }.forEach { mate.one.feed($0) } } }
    if let mate, let same = Ears.as(mate.format, buffer) { mate.one.feed(same) }
  }

  // The sentence is over. Its best text, and the ears are free for the next one.
  // `room`: a call in another app. That never goes to a speech service.
  // `asked`: somebody held the key and talked, so it counts whatever else was to be heard.
  @MainActor func settle(room: Bool = false, asked: Bool = false) async -> String {
    let mine = wanted
    // A short second sentence can end before its recogniser is ready.
    // Give it its queued buffers before detaching the sentence.
    for _ in 0..<50 {
      guard mine == wanted, on else { return "" }
      guard queue.sync(execute: { sentence && now == nil && making }) else { break }
      try? await Task.sleep(nanoseconds: 20_000_000)
    }
    guard mine == wanted, on else { return "" }
    let service = room ? "" : Settings.hearing
    let (done, sound, again, spoken, also, theirs, live) = queue.sync { () -> (Recogniser?, Data?, [AVAudioPCMBuffer], Double, Spare?, Bool, String) in
      guard sentence else { return (nil, nil, [], 0, nil, false, "") }
      let live = lead.most
      let theirs = !asked && video
      let also = mate
      mate = nil
      let again = voiced > 0.15 ? said : [], spoken = voiced // a click or a cough is not worth it
      said = []
      sentence = false
      let sound = service.isEmpty || kept.isEmpty ? nil : Hearing.wav(kept, rate: keptRate)
      kept = []
      let done = now
      if done == nil { held.removeAll() }
      now = nil
      if let one = next { next = nil; if one.broken { one.cancel() } else { take(one) } }
      return (done, sound, again, spoken, also, theirs, live)
    }
    guard done != nil || again.count > 8 else { return "" }
    if theirs { // the video's words are nobody's
      journal("ears: a sentence of this Mac's own sound, left out")
      done?.cancel()
      also?.one.cancel()
      getReady()
      Task { await keepReady() }
      return ""
    }
    let names = sound == nil ? [] : Words.shared.hints([])
    async let better: Result<String, Error>? = Ears.ask(service, sound, names)
    let over = Date(), named = also.map { mate in Ending { await mate.one.finish() } }
    let quick = done == nil ? "" : await Ending { await done?.finish() ?? "" }.words(within: also == nil ? 8 : 0.9)
    guard mine == wanted, on else { return "" }
    if quick == nil { journal("ears: a recogniser did not finish, the words so far or the other one's are taken"); done?.cancel() }
    let heard = await named?.words(within: quick == nil ? 1.2 : max(0, (spoken < 1.1 ? 0.7 : 0.35) - Date().timeIntervalSince(over)))
    if heard == nil { also?.one.cancel() }
    var text = quick ?? heard ?? live
    guard mine == wanted, on else { return "" }
    if quick != nil, let other = heard, !other.isEmpty {
      if text.isEmpty || spoken < 1.1 && !ShortWords.known(text) && ShortWords.known(other) { text = other } else { text = TwoEars.together(text, other, Words.shared.hints(queue.sync { seen.isEmpty ? Names.known : seen })) }
    }
    if also != nil { getReady() }
    guard mine == wanted, on else { return "" }
    // The one that waited heard nothing: a new one listens to the same sound.
    if text.isEmpty, spoken > 0.3, again.count > 8 {
      journal("ears: a sentence without words, heard again")
      let one = makeRecogniser()
      if (try? await one.start(names: Words.shared.hints([]))) != nil { again.forEach { one.feed($0) }; text = await Ending { await one.finish() }.words(within: 8) ?? "" }
      if text.isEmpty { one.cancel() }
      guard mine == wanted, on else { return "" }
    }
    Task { await keepReady() }
    guard !text.isEmpty else { return "" } // a noise, whatever the service makes of it
    switch await better {
    case .success(let words)?: return words.isEmpty ? text : words
    case .failure(let error)?: await MainActor.run { onTrouble("\(error.localizedDescription) This Mac's own words were used.") }; return text
    case nil: return text
    }
  }

  // ── Two pairs of ears ──
  // The quick ears make half the mistakes, but nobody can tell them which names to expect.
  // Apple's recogniser can be told. So it listens along, and where it has heard one of
  // those names, its words are taken. On its own it is also better at a word or two alone.
  private var mate: Spare?
  private var seen: [Name] = [] // the names on this Mac and on the screen
  private func joinIn() { // on the queue, when a sentence begins
    guard now is QuickRecogniser, mate == nil, let one = spare, !one.one.broken, one.language == Settings.language else { return }
    spare = nil
    mate = one
    show(one.one, first: false)
  }
  private static func `as`(_ format: AVAudioFormat, _ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
    if buffer.format == format { return buffer }
    guard let converter = AVAudioConverter(from: buffer.format, to: format), let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32) else { return nil }
    var given = false
    converter.convert(to: out, error: nil) { _, status in
      if given { status.pointee = .noDataNow; return nil }
      given = true
      status.pointee = .haveData
      return buffer
    }
    return out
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
    ahead = false
    guarded = false
    lookAfter(false)
    close()
    queue.async {
      self.round += 1
      self.now?.cancel()
      // The one for the next sentence has heard nothing yet: it waits for the next time.
      if let next = self.next, !(next is QuickRecogniser), let format = self.format, self.spare == nil, !next.broken { self.spare = Spare(one: next, format: format, language: Settings.language) } else { self.next?.cancel() }
      self.said = []
      self.mate?.one.cancel()
      self.mate = nil
      self.now = nil
      self.next = nil
      self.format = nil
      self.passage = Passage()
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

// What people say as a word or two alone.
enum ShortWords {
  static let all = ["mute", "unmute", "stop", "pause", "play", "louder", "quieter", "brighter", "darker", "undo", "redo", "copy", "paste", "cut", "save", "send", "delete", "enter", "escape", "cancel", "close", "back", "next", "previous", "go back", "go forward", "next tab", "previous tab", "close tab", "new tab", "full screen", "scroll down", "scroll up", "next song", "previous song", "refresh", "zoom in", "zoom out", "minimize", "yes", "no", "okay", "thanks", "thank you", "hey", "hello", "hey Glide", "Glide", "again", "more", "less", "continue", "wait"]
  private static let plain = Set(all.map { $0.lowercased() })
  static func known(_ text: String) -> Bool { plain.contains(text.lowercased().filter { $0.isLetter || $0 == " " }.trimmingCharacters(in: .whitespaces)) }
}

// ── Names somebody may say now ───────────────────────────────────────────

enum Names {
  private static let lock = NSLock()
  private static var found: [Name] = []
  private static var apps: [Name] { get { lock.lock(); defer { lock.unlock() }; return found } set { lock.lock(); found = newValue; lock.unlock() } }

  // The apps on this Mac, and names in the window in front. Looking takes a
  // quarter of a second at most, and what it finds goes to the recogniser only.
  // The same window is looked at again after a minute. Nothing of this waits on
  // the main thread, which shows the words that are being said.
  static func now() async -> [Name] {
    await withCheckedContinuation { done in
      looks.async {
        if apps.isEmpty { apps = installed() }
        let app = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        if last.app != app || Date().timeIntervalSince(last.at) > 60 { last = (app, Date(), pick(onScreen(within: 0.25))) }
        done.resume(returning: last.names + apps)
      }
    }
  }
  private static let looks = DispatchQueue(label: "glide.names", qos: .utility)
  private static var last: (app: pid_t, at: Date, names: [Name]) = (0, .distantPast, []) // belongs to `looks`

  private static func installed() -> [Name] {
    var names = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
    for folder in ["/Applications", "/System/Applications", "/Applications/Utilities", NSHomeDirectory() + "/Applications"] {
      names += ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
    }
    return NSOrderedSet(array: names + ["Glide"]).array.compactMap { $0 as? String }.filter { $0.count > 2 && $0.count < 40 }.map { Name(text: $0, kind: .app) }
  }

  static var known: [Name] { apps }

  private static func onScreen(within seconds: Double) -> [String] {
    guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid(), !Settings.privateApps.contains(app.bundleIdentifier ?? "") else { return [] }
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
        if odd || (word.first!.isUppercase && word.dropFirst().contains(where: \.isLowercase) && !Lexicon.has(word)) { names.append(word) }
      }
      if names.count > 120 { break }
    }
    return NSOrderedSet(array: names).array.compactMap { $0 as? String }.prefix(40).map { Name(text: $0, kind: .screen) }
  }
}

// The word list every Mac has, read where it lies on the disk. Any thread may ask.
enum Lexicon {
  private static let words: Data? = try? Data(contentsOf: URL(fileURLWithPath: "/usr/share/dict/words"), options: .alwaysMapped)
  static func has(_ word: String) -> Bool {
    let word = word.lowercased()
    guard let words, word.allSatisfy({ $0.isASCII && $0.isLetter }) else { return true } // not for this list to say
    if find(word, words) { return true }
    // It knows few endings: "videos", "opened", "running", "nicely".
    for (end, instead) in [("ies", ["y"]), ("es", ["", "e"]), ("s", [""]), ("ied", ["y"]), ("ed", ["", "e"]), ("ing", ["", "e"]), ("er", ["", "e"]), ("est", ["", "e"]), ("ly", [""]), ("'s", [""])] where word.hasSuffix(end) && word.count > end.count + 2 {
      let stem = String(word.dropLast(end.count))
      if instead.contains(where: { find(stem + $0, words) }) { return true }
      if stem.count > 3, stem.last == stem.dropLast().last, find(String(stem.dropLast()), words) { return true }
    }
    return false
  }
  private static func find(_ word: String, _ words: Data) -> Bool {
    let want = Array(word.utf8)
    return words.withUnsafeBytes { (all: UnsafeRawBufferPointer) -> Bool in
      var low = 0, high = all.count
      while low < high {
        var from = (low + high) / 2
        while from > low && all[from - 1] != 10 { from -= 1 }
        var to = from
        while to < all.count && all[to] != 10 { to += 1 }
        // Capitals count like small letters, as in the list itself.
        var order = 0, index = 0
        while order == 0 {
          let a = index < want.count ? Int(want[index]) : -1, b = from + index < to ? Int(all[from + index] | 32) : -1
          if a == -1 && b == -1 { return true }
          order = a < b ? -1 : a > b ? 1 : 0
          index += 1
        }
        if order < 0 { high = from } else { low = to + 1 }
      }
      return false
    }
  }
}
