// Quick ears: NVIDIA's Parakeet TDT 0.6B v2 on the Neural Engine of a Mac with Apple
// silicon. It is free, runs on this Mac alone, and has the first right word in about half
// the time Apple's recogniser needs, with half the mistakes. English only.
//
// The model takes a sentence as a whole, so the sentence so far is read again every few
// moments; one reading takes about 65 ms. It holds half a gigabyte while somebody talks,
// and macOS may take that back a few seconds later. So it stays open: opening it for every
// voice made the first words half a second late.
//
// Weights: NVIDIA, CC BY 4.0, https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2, made
// ready for the Neural Engine by FluidInference (CC BY 4.0). They are downloaded only
// when somebody asks for them, and every file is checked.

import AVFoundation
import CoreML
import CryptoKit
import SwiftUI

final class QuickEars: ObservableObject {
  static let shared = QuickEars()
  enum State: Equatable { case none, loading(Double), preparing, ready, failed(String) }
  @Published private(set) var state = State.none

  static let megabytes = 464
  private static let from = "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml/resolve/ee09c569f73759e6d44c9bd16766f477b2b36d39/"
  private static let files: [(name: String, size: Int, sum: String)] = [
    ("Encoder.mlmodelc/analytics/coremldata.bin", 243, "42e638870d73f26b332918a3496ce36793fbb413a81cbd3d16ba01328637a105"),
    ("JointDecision.mlmodelc/analytics/coremldata.bin", 243, "f1183ba213bb94a918c8d2cad19ab045320618f97f6ca662245b3936d7b090f7"),
    ("Decoder.mlmodelc/analytics/coremldata.bin", 243, "46de1a6fe2e49d19a2125bc91acf020df7f2aea84ba821532aade8427a440b05"),
    ("Preprocessor.mlmodelc/analytics/coremldata.bin", 243, "03ab3c1327a054c54c07a40325db967ec574f2c91dcc8192bfa44aa561bcf2d8"),
    ("Encoder.mlmodelc/coremldata.bin", 485, "4def7aa848599ad0e17a8b9a982edcdbf33cf92e1f4b798de32e2ca0bc74b030"),
    ("Preprocessor.mlmodelc/coremldata.bin", 494, "d88ea1fc349459c9e100d6a96688c5b29a1f0d865f544be103001724b986b6d6"),
    ("JointDecision.mlmodelc/coremldata.bin", 534, "e2c6752f1c8cf2d3f6f26ec93195c9bfa759ad59edf9f806696a138154f96f11"),
    ("Decoder.mlmodelc/coremldata.bin", 554, "d200ca07694a347f6d02a3886a062ae839831e094e443222f2e48a14945966a8"),
    ("Encoder.mlmodelc/metadata.json", 2926, "58222fbc48c13c49d9715567803cd50cb9c23e4360462e0f8ffcea59a2c73c63"),
    ("JointDecision.mlmodelc/metadata.json", 2936, "ba8d309417b9acd4a175fdb15687de6a941db2f5b06666a60e7cf3cc8e2d3c3c"),
    ("Preprocessor.mlmodelc/metadata.json", 2974, "fb16c581ff5e1b962e7cb2181ed892cd32f9f84c12b6e80ff3e089f28e35bcbb"),
    ("Decoder.mlmodelc/metadata.json", 3427, "90a279b822496316458febc0ce761ab05954fadd9d66aa97bea077a35fc8f2b2"),
    ("JointDecision.mlmodelc/model.mil", 9722, "93bf82042235127cb81ab537dcae47a1c2e7e242ce4ffdaf772981b45eedc4f0"),
    ("Decoder.mlmodelc/model.mil", 13106, "7b95a5a6b672c652000348a67b6d4d92bb8e176b978c6666fe73c28a4d7ec579"),
    ("parakeet_vocab.json", 18762, "57019fe3c745772ca83a1b048a4bb951cd51329504ea33d4d83316b96e279a97"),
    ("Preprocessor.mlmodelc/model.mil", 27166, "3e06d16fd061294c8a75be68c43a3b1ed1f593d4a9c35249e9cdbccadc59721e"),
    ("Preprocessor.mlmodelc/weights/weight.bin", 298880, "a5f7df6c7f47147ae9486fe18cc7792f9a44d093ec3c6a11e91ef2dc363c48dc"),
    ("Encoder.mlmodelc/model.mil", 959769, "ed7b19156ca29fa7dfd6891deb9fda4b0e8893f68597c985d135736546a43808"),
    ("JointDecision.mlmodelc/weights/weight.bin", 3453388, "ca22a65903a05e64137677da608077578a8606090a598abf4875fa6199aaa19d"),
    ("Decoder.mlmodelc/weights/weight.bin", 14429952, "27d26890221d82322c1092fd99d7b40578e435d5cf4b83c887c42603caf97aba"),
    ("Encoder.mlmodelc/weights/weight.bin", 445187200, "4adc7ad44f9d05e1bffeb2b06d3bb02861a5c7602dff63a6b494aed3bf8a6c3e"),
  ]
  static var folder: URL { ProcessInfo.processInfo.environment["GLIDE_QUICK_EARS"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Glide/models/parakeet-tdt-0.6b-v2") }

  // Which Macs can have it.
  static var possible: Bool {
    #if arch(arm64)
    if #available(macOS 14.0, *) { return true }
    #endif
    return false
  }
  // English is all it knows.
  static var speaks: Bool { (Settings.language.isEmpty ? Locale.current : Locale(identifier: Settings.language)).identifier.hasPrefix("en") }
  // Only once it has been opened before in this run: the very first time takes half a minute.
  var usable: Bool { state == .ready && Settings.quick && QuickEars.speaks }

  private let work = DispatchQueue(label: "glide.quick ears", qos: .userInitiated)
  private var fetching: Task<Void, Never>?

  private static func whole(_ sums: Bool) -> Bool {
    files.allSatisfy { file in
      let url = folder.appendingPathComponent(file.name)
      guard (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) == file.size else { return false }
      return !sums || sum(url) == file.sum
    }
  }
  private static func sum(_ url: URL) -> String {
    guard let file = try? FileHandle(forReadingFrom: url) else { return "" }
    defer { try? file.close() }
    var all = SHA256()
    while let part = try? file.read(upToCount: 4 << 20), !part.isEmpty { all.update(data: part) }
    return all.finalize().map { String(format: "%02x", $0) }.joined()
  }

  // At the start of the app: is it there? Then it is made ready in the background.
  func wake() {
    guard QuickEars.possible, Settings.quick, state == .none else { return }
    work.async { if QuickEars.whole(false) { self.prepare() } }
  }
  func fetch() {
    guard QuickEars.possible, fetching == nil else { return }
    Settings.quick = true
    set(.loading(0))
    fetching = Task { [weak self] in
      do {
        let all = Double(QuickEars.files.reduce(0) { $0 + $1.size })
        var done = 0.0
        for file in QuickEars.files {
          let to = QuickEars.folder.appendingPathComponent(file.name)
          if (try? FileManager.default.attributesOfItem(atPath: to.path)[.size] as? Int) != file.size || QuickEars.sum(to) != file.sum {
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            let before = done
            let got = try await Fetch().file(URL(string: QuickEars.from + file.name)!) { part in self?.set(.loading((before + part * Double(file.size)) / all)) }
            guard QuickEars.sum(got) == file.sum else { try? FileManager.default.removeItem(at: got); throw Problem("The download was damaged. Try again.") }
            try? FileManager.default.removeItem(at: to)
            try FileManager.default.moveItem(at: got, to: to)
          }
          done += Double(file.size)
          self?.set(.loading(done / all))
        }
        self?.work.async { self?.prepare() }
      } catch { if !(error is CancellationError) { self?.set(.failed(error.localizedDescription)) } else { self?.set(.none) } }
      self?.fetching = nil
    }
  }
  func remove() {
    fetching?.cancel()
    Settings.quick = false
    work.async { self.model = nil; try? FileManager.default.removeItem(at: QuickEars.folder); self.set(.none) }
  }
  private func set(_ now: State) { DispatchQueue.main.async { self.state = now } }

  // Everything below belongs to `work`.
  private var model: AnyObject?
  private func prepare() {
    #if arch(arm64)
    guard #available(macOS 14.0, *) else { return }
    set(.preparing)
    let begun = Date()
    guard let one = try? Parakeet(QuickEars.folder), (try? one.read([Float](repeating: 0, count: 16000)[...])) != nil else { set(.failed("This Mac could not open it.")); return }
    journal("quick ears: ready after \(Int(Date().timeIntervalSince(begun) * 1000)) ms")
    model = one
    set(.ready)
    #endif
  }
  func read(_ sound: [Float], _ done: @escaping ([(word: String, at: Double)]?) -> Void) {
    work.async {
      #if arch(arm64)
      if #available(macOS 14.0, *), let model = self.model as? Parakeet, let words = try? model.read(sound[...]) { done(words); return }
      #endif
      journal("quick ears: did not answer, Apple's recogniser goes on")
      self.model = nil
      self.set(.failed("It stopped answering. Glide uses Apple's recogniser."))
      done(nil)
    }
  }
}

// One file, with how far it is.
private final class Fetch: NSObject, URLSessionDownloadDelegate {
  private var told: (Double) -> Void = { _ in }, end: CheckedContinuation<URL, Error>?
  func file(_ url: URL, _ told: @escaping (Double) -> Void) async throws -> URL {
    self.told = told
    let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    let task = session.downloadTask(with: url)
    return try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { end = $0; task.resume() } } onCancel: { task.cancel() }
  }
  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten got: Int64, totalBytesExpectedToWrite all: Int64) { if all > 0 { told(Double(got) / Double(all)) } }
  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo place: URL) {
    let keep = FileManager.default.temporaryDirectory.appendingPathComponent("glide-" + UUID().uuidString)
    let fine = (downloadTask.response as? HTTPURLResponse)?.statusCode == 200
    do { guard fine else { throw Problem("The server did not send it. Try again later.") }; try FileManager.default.moveItem(at: place, to: keep); end?.resume(returning: keep) } catch { end?.resume(throwing: error) }
    end = nil
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { if let error { end?.resume(throwing: error); end = nil } }
}

// ── The model ────────────────────────────────────────────────────────────

#if arch(arm64)
@available(macOS 14.0, *)
private final class Parakeet {
  static let longest = 240_000, blank = 1024 // 15 seconds; and the sign for "nothing here"
  private let sound: MLModel, network: MLModel, memory: MLModel, choice: MLModel, pieces: [Int: String]
  private let audio: MLMultiArray, length: MLMultiArray, one: MLMultiArray, last: MLMultiArray, moment: MLMultiArray

  init(_ folder: URL) throws {
    func open(_ name: String, _ units: MLComputeUnits) throws -> MLModel {
      let how = MLModelConfiguration()
      how.computeUnits = units
      return try MLModel(contentsOf: folder.appendingPathComponent(name + ".mlmodelc"), configuration: how)
    }
    sound = try open("Preprocessor", .cpuOnly)
    network = try open("Encoder", .cpuAndNeuralEngine)
    memory = try open("Decoder", .cpuOnly)
    choice = try open("JointDecision", .cpuOnly)
    let list = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("parakeet_vocab.json"))) as? [String: String] ?? [:]
    pieces = Dictionary(uniqueKeysWithValues: list.compactMap { key, value in Int(key).map { ($0, value) } })
    audio = try MLMultiArray(shape: [1, Parakeet.longest as NSNumber], dataType: .float32)
    length = try MLMultiArray(shape: [1], dataType: .int32)
    one = try MLMultiArray(shape: [1], dataType: .int32)
    last = try MLMultiArray(shape: [1, 1], dataType: .int32)
    moment = try MLMultiArray(shape: [1, 1024, 1], dataType: .float32)
    one[0] = 1
  }

  // The words in up to 15 seconds of sound (16,000 values a second), and when each begins.
  func read(_ samples: ArraySlice<Float>) throws -> [(word: String, at: Double)] {
    let count = min(samples.count, Parakeet.longest), into = audio.dataPointer.bindMemory(to: Float.self, capacity: Parakeet.longest)
    memset(into, 0, Parakeet.longest * 4)
    samples.prefix(count).withUnsafeBufferPointer { if let from = $0.baseAddress { into.update(from: from, count: count) } }
    length[0] = count as NSNumber
    let mel = try sound.prediction(from: MLDictionaryFeatureProvider(dictionary: ["audio_signal": audio, "audio_length": length]))
    guard let picture = mel.featureValue(for: "mel"), let wide = mel.featureValue(for: "mel_length") else { return [] }
    let seen = try network.prediction(from: MLDictionaryFeatureProvider(dictionary: ["mel": picture, "mel_length": wide]))
    guard let all = seen.featureValue(for: "encoder")?.multiArrayValue, let many = seen.featureValue(for: "encoder_length")?.multiArrayValue else { return [] }
    let moments = min(all.shape[2].intValue, many[0].intValue), step = all.strides.map(\.intValue), line = moment.dataPointer.bindMemory(to: Float.self, capacity: 1024)

    var h = try MLMultiArray(shape: [2, 1, 640], dataType: .float32), c = try MLMultiArray(shape: [2, 1, 640], dataType: .float32)
    memset(h.dataPointer, 0, 1280 * 4)
    memset(c.dataPointer, 0, 1280 * 4)
    func remember(_ token: Int) throws -> MLMultiArray? {
      last[0] = token as NSNumber
      let out = try memory.prediction(from: MLDictionaryFeatureProvider(dictionary: ["targets": last, "target_length": one, "h_in": h, "c_in": c]))
      h = out.featureValue(for: "h_out")?.multiArrayValue ?? h
      c = out.featureValue(for: "c_out")?.multiArrayValue ?? c
      return out.featureValue(for: "decoder")?.multiArrayValue
    }
    guard var state = try remember(Parakeet.blank) else { return [] }
    var words: [(word: String, at: Double)] = [], at = 0, here = 0
    while at < moments {
      if all.dataType == .float16 {
        let from = all.dataPointer.bindMemory(to: Float16.self, capacity: 1)
        for index in 0..<1024 { line[index] = Float(from[index * step[1] + at * step[2]]) }
      } else {
        let from = all.dataPointer.bindMemory(to: Float.self, capacity: 1)
        for index in 0..<1024 { line[index] = from[index * step[1] + at * step[2]] }
      }
      let out = try choice.prediction(from: MLDictionaryFeatureProvider(dictionary: ["encoder_step": moment, "decoder_step": state]))
      guard let token = out.featureValue(for: "token_id")?.multiArrayValue?[0].intValue, let on = out.featureValue(for: "duration")?.multiArrayValue?[0].intValue else { break }
      if token == Parakeet.blank { at += max(1, on); here = 0; continue }
      let piece = pieces[token] ?? ""
      if piece.hasPrefix("▁") || words.isEmpty { words.append((piece.replacingOccurrences(of: "▁", with: ""), Double(at) * 0.08)) } else { words[words.count - 1].word += piece }
      state = try remember(token) ?? state
      here += 1
      if on > 0 { at += on; here = 0 } else if here > 9 { at += 1; here = 0 }
    }
    return words
  }
}
#endif

// ── Hearing one sentence with it ─────────────────────────────────────────

final class QuickRecogniser: Recogniser {
  var onText: (String) -> Void = { _ in }
  private let lock = NSLock()
  private var sound: [Float] = [], kept = "", over = false, newest = "", failed = false
  private var read = 0, reading = 0 // how much of the sound the last reading had, and the one under way has
  var broken: Bool { lock.lock(); defer { lock.unlock() }; return failed }
  private static let every = 2560 // new sound before it is read again: 160 ms
  private static let pause = 0.5 // seconds of quiet after the last word that are read with it
  private static let lead = 11200 // sound kept from before somebody goes on: the 0.7 s it can take to notice a voice
  private var quiet = 0.0
  // For how many seconds nobody has talked, as the ears know it.
  func quiet(for seconds: Double) { lock.withLock { quiet = seconds } }

  func start(names: [String]) async throws -> AVAudioFormat { AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)! }
  func expect(_ names: [String]) async {} // Words.fix puts the names right afterwards

  func feed(_ buffer: AVAudioPCMBuffer) {
    // Whole numbers or fractions: the one before it may have been Apple's.
    let count = Int(buffer.frameLength), step = buffer.stride
    guard buffer.format.sampleRate == 16000, count > 0 else { return }
    var part = [Float](repeating: 0, count: count)
    if let data = buffer.floatChannelData?[0] { for index in 0..<count { part[index] = data[index * step] } } else if let data = buffer.int16ChannelData?[0] { for index in 0..<count { part[index] = Float(data[index * step]) / 32768 } } else { return }
    lock.lock()
    sound.append(contentsOf: part)
    lock.unlock()
    next()
  }

  // Always the newest sound, never a line of old ones.
  private func next() {
    lock.lock()
    guard reading == 0, !over, sound.count - read >= QuickRecogniser.every else { lock.unlock(); return }
    // Read again, the same words can come out as others, and at 15 seconds the oldest are lost.
    // Beside music the ears may miss a voice, and a soft one is quiet: only what is neither is left out.
    if read > 0, quiet >= Double(sound.count - read) / 16000 + QuickRecogniser.pause, QuickRecogniser.still(sound[read...]) {
      sound.removeSubrange(read..<max(read, sound.count - QuickRecogniser.lead))
      lock.unlock()
      return
    }
    let now = sound
    reading = now.count
    lock.unlock()
    QuickEars.shared.read(now) { [weak self] words in
      guard let self else { return }
      self.lock.lock()
      self.reading = 0
      self.read = now.count
      if words == nil { self.failed = true }
      let text = self.join(words ?? [], of: now, final: self.over)
      let news = !text.isEmpty && text != self.newest
      if news { self.newest = text }
      let live = news && !self.over
      self.lock.unlock()
      if live { self.onText(QuickRecogniser.live(text)) }
      self.next()
    }
  }

  // Under the lock. What is older than the model can take at once is settled, in the longest pause there was:
  // in the middle of speech the word at the cut comes out wrong, twice or not at all.
  private func join(_ words: [(word: String, at: Double)], of now: [Float], final: Bool = false) -> String {
    let seconds = Double(now.count) / 16000
    func gap(_ index: Int) -> Double { words[index].at - words[index - 1].at }
    let old = words.indices.dropFirst().filter { words[$0].at < seconds - 4 }
    if !final, seconds > 13, let cut = old.filter({ words[$0].at > seconds - 10 }).max(by: { gap($0) < gap($1) }) ?? old.last {
      kept = SpeechGate.join(kept, words[..<cut].map(\.word).joined(separator: " "))
      let from = max(0, Int((words[cut].at - (gap(cut) > 1 ? 0.4 : 0.08)) * 16000))
      sound.removeFirst(min(from, sound.count))
      read = 0
      return SpeechGate.join(kept, words[cut...].map(\.word).joined(separator: " "))
    }
    // The first quarter of a second of any voice sounds like "Mm-hmm" to it.
    let text = words.map(\.word).joined(separator: " ")
    if !final, kept.isEmpty, QuickRecogniser.voice(now[...]) < 0.5, QuickRecogniser.hum.contains(text.lowercased().filter { $0.isLetter }) { return "" }
    return SpeechGate.join(kept, text)
  }
  private static let hum: Set<String> = ["mmhmm", "hmm", "mm", "mhm", "yeah", "ohyeah", "oh", "uh", "um", "really", "huh", "ah", "uhhuh", "ooh", "okay", "yep", "the", "i"]
  private static func voice(_ now: ArraySlice<Float>, above least: Float = 0.0002) -> Double {
    var loud = 0
    for from in stride(from: now.startIndex, to: now.endIndex - 160, by: 160) { var sum: Float = 0; for index in from..<from + 160 { sum += now[index] * now[index] }; if sum / 160 > least { loud += 1 } }
    return Double(loud) * 0.01
  }
  private static func still(_ now: ArraySlice<Float>) -> Bool { voice(now, above: 0.00003) < 0.02 }
  // While it goes on, a full stop at the end is only a guess.
  private static func live(_ text: String) -> String { var out = text; while let last = out.last, ".?!,".contains(last) { out.removeLast() }; return out }

  // The last reading has all of the sentence as a rule, because the pause after it was read as well. One more
  // would only take time, on a busy Mac a second or two.
  func finish() async -> String {
    let now: [Float] = lock.withLock { over = true; return sound }
    guard now.count > 1600 else { return newest }
    func covers(_ count: Int) -> Bool { count > 0 && QuickRecogniser.still(now[min(count, now.count)...]) }
    while true {
      let (had, has, text) = lock.withLock { (read, reading, newest) }
      if has == 0, covers(had), !text.isEmpty { return text }
      guard covers(has) else { break }
      try? await Task.sleep(nanoseconds: 4_000_000)
    }
    return await withCheckedContinuation { done in
      QuickEars.shared.read(now) { words in
        self.lock.lock()
        if words == nil { self.failed = true }
        let text = words.map { self.join($0, of: now, final: true) } ?? self.newest
        self.lock.unlock()
        done.resume(returning: text.trimmingCharacters(in: .whitespaces))
      }
    }
  }
  func cancel() { lock.lock(); over = true; sound = []; lock.unlock() }
}
