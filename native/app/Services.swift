// Speech services of your own, for people who want them. Without one everything
// stays on this Mac.
//
//   Hearing   the Mac shows the words while you talk; the finished sentence goes to
//             the service once, and its words are used. No answer in three seconds:
//             the Mac's words count, so nothing ever waits for the network.
//   Voice     Glide says its answer to what you said: with the Mac's own voice or
//             with a service, which starts to talk while the rest is still coming.
//
// Every service is one request. To add one, add it to the list and to its switch.

import AppKit
import AVFoundation

struct Service: Identifiable {
  let id: String, name: String, page: String // where people get their key
  static let own = "own"                     // an address that works like OpenAI's
  static let router = Service(id: "openrouter", name: "OpenRouter", page: "https://openrouter.ai/keys")
  static let grok = Service(id: "xai", name: "Grok · xAI API", page: "https://console.x.ai")
  static let ears = [
    router, grok,
    Service(id: "mistral", name: "Mistral", page: "https://console.mistral.ai/api-keys"),
    Service(id: "deepgram", name: "Deepgram", page: "https://console.deepgram.com"),
    Service(id: "openai", name: "OpenAI", page: "https://platform.openai.com/api-keys"),
    Service(id: "elevenlabs", name: "ElevenLabs", page: "https://elevenlabs.io/app/settings/api-keys"),
    Service(id: "groq", name: "Groq", page: "https://console.groq.com/keys"),
    Service(id: "assemblyai", name: "AssemblyAI", page: "https://www.assemblyai.com/dashboard"),
    Service(id: own, name: "Another service", page: ""),
  ]
  static let voices = [
    router, grok,
    Service(id: "groq", name: "Groq", page: "https://console.groq.com/keys"),
    Service(id: "azure", name: "Azure Speech", page: "https://portal.azure.com"),
    Service(id: "elevenlabs", name: "ElevenLabs", page: "https://elevenlabs.io/app/settings/api-keys"),
    Service(id: "cartesia", name: "Cartesia", page: "https://play.cartesia.ai/keys"),
    Service(id: "deepgram", name: "Deepgram", page: "https://console.deepgram.com"),
    Service(id: "fish", name: "Fish Audio", page: "https://fish.audio/app/api-keys"),
    Service(id: own, name: "Another service", page: ""),
  ]
  static func name(_ id: String) -> String { (ears + voices).first { $0.id == id }?.name ?? id }
  static func key(_ id: String) throws -> String {
    if testing != nil { return ProcessInfo.processInfo.environment["GLIDE_QA_KEY"] ?? "test-key" }
    switch Credentials.login.key("speech " + id) {
    case .value(let key): return key
    case .missing where id == own: return ""
    case .missing: throw Problem("Add a key for \(name(id)) in Voice settings.")
    case .unavailable: throw Problem("In Voice settings, choose Try it to unlock the key or paste it and choose Use for session.")
    }
  }

  // Tests answer in the services' place.
  static func url(_ text: String) throws -> URL {
    guard var url = URLComponents(string: text), url.scheme == "https" || url.scheme == "http", url.host != nil else { throw Problem("The address has to start with https:// or http://.") }
    if testing != nil, let stand = ProcessInfo.processInfo.environment["GLIDE_SPEECH"], let other = URLComponents(string: stand) { url.path = other.path + "/" + (url.host ?? "") + url.path; url.scheme = other.scheme; url.host = other.host; url.port = other.port }
    return url.url!
  }
  static func own(_ path: String, _ base: String) -> String { (base.hasSuffix("/") ? String(base.dropLast()) : base) + path }

  // `said`: what the service answered instead, if it says why.
  static func check(_ response: URLResponse, _ id: String, _ said: Data = Data()) throws {
    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard code != 200 else { return }
    let all = (try? JSONSerialization.jsonObject(with: said)) as? [String: Any]
    let why = ((all?["error"] as? [String: Any])?["message"] ?? all?["message"] ?? all?["error"]) as? String ?? ""
    if why.range(of: #"(reference|voice)\b.*not found|(unknown|invalid|no such) voice"#, options: [.regularExpression, .caseInsensitive]) != nil { throw Problem("\(name(id)) does not know this voice. Check the voice ID.") }
    switch code {
    case 401, 403: throw Problem("\(name(id)) did not accept the key.")
    case 402: throw Problem("\(name(id)) wants credit on your account first.")
    case 429: throw Problem("\(name(id)) says it is asked too often. Wait a moment.")
    default: throw Problem("\(name(id)) could not do it (\(why.isEmpty ? "error \(code)" : String(why.prefix(120)))).")
    }
  }
}

// ── Hearing ──────────────────────────────────────────────────────────────

enum Hearing {
  static func wav(_ samples: [Int16], rate: Int) -> Data {
    var data = Data(capacity: 44 + samples.count * 2)
    func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    data.append(contentsOf: Array("RIFF".utf8)); add(UInt32(36 + samples.count * 2)); data.append(contentsOf: Array("WAVEfmt ".utf8)); add(UInt32(16))
    add(UInt16(1)); add(UInt16(1)); add(UInt32(rate)); add(UInt32(rate * 2)); add(UInt16(2)); add(UInt16(16))
    data.append(contentsOf: Array("data".utf8)); add(UInt32(samples.count * 2))
    samples.withUnsafeBytes { data.append(contentsOf: $0) }
    return data
  }

  // `names`: only the words somebody added or taught, never what is on the screen.
  static func request(_ id: String, _ sound: Data, names: [String], language: String) throws -> URLRequest {
    let key = try Service.key(id), names = Array(names.filter { $0.count < 50 && !$0.contains { "<>{}[]\\\r\n".contains($0) } }.prefix(50))
    var form: [(String, String)] = []
    switch id {
    case "openrouter":
      let model = Settings.own("ears openrouter model")
      var request = post(try Service.url("https://openrouter.ai/api/v1/audio/transcriptions"),
                         ["Authorization": "Bearer \(key)", "Content-Type": "application/json"])
      let body: [String: Any] = ["model": model.isEmpty ? "openai/whisper-1" : model, "language": language,
                                  "input_audio": ["format": "wav", "data": sound.base64EncodedString()]]
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
      return request
    case "xai":
      return multipart(try Service.url("https://api.grok.com/v1/stt"), ["Authorization": "Bearer \(key)"],
                       [("model","grok-voice-transcribe-2.0")], "file", sound)
    case "mistral":
      return multipart(try Service.url("https://api.mistral.ai/v1/audio/transcriptions"), ["Authorization": "Bearer \(key)"],
                       [("model","voxtral-mini-latest"), ("language",language)], "file", sound)
    case "deepgram":
      var url = URLComponents(url: try Service.url("https://api.deepgram.com/v1/listen"), resolvingAgainstBaseURL: false)!
      url.queryItems = [URLQueryItem(name: "model", value: "nova-3"), URLQueryItem(name: "smart_format", value: "true"), URLQueryItem(name: "language", value: language)] + names.map { URLQueryItem(name: "keyterm", value: $0) }
      var request = post(url.url!, ["Authorization": "Token \(key)", "Content-Type": "audio/wav"])
      request.httpBody = sound
      return request
    case "elevenlabs":
      form = [("model_id", "scribe_v2"), ("language_code", language), ("tag_audio_events", "false")] + names.map { ("keyterms", $0) }
      return multipart(try Service.url("https://api.elevenlabs.io/v1/speech-to-text"), ["xi-api-key": key], form, "file", sound)
    case "assemblyai":
      var config: [String: Any] = ["language_codes": [language]]
      if !names.isEmpty { config["keyterms_prompt"] = names }
      form = [("config", String(decoding: try JSONSerialization.data(withJSONObject: config), as: UTF8.self))]
      return multipart(try Service.url("https://sync.assemblyai.com/v1/transcribe"), ["Authorization": key, "X-AAI-Model": "universal-3-6-pro"], form, "audio", sound)
    case "openai":
      form = [("model", "gpt-transcribe"), ("response_format", "json"), ("languages[]", language)] + names.map { ("keywords[]", $0) }
      return multipart(try Service.url("https://api.openai.com/v1/audio/transcriptions"), ["Authorization": "Bearer \(key)"], form, "file", sound)
    default:
      let groq = id == "groq", address = groq ? "https://api.groq.com/openai/v1/audio/transcriptions" : Service.own("/audio/transcriptions", Settings.own("ears address"))
      form = [("model", groq ? "whisper-large-v3-turbo" : Settings.own("ears model")), ("response_format", "json"), ("language", language)]
      if !names.isEmpty { form.append(("prompt", names.prefix(25).joined(separator: ", "))) }
      return multipart(try Service.url(address), key.isEmpty ? [:] : ["Authorization": "Bearer \(key)"], form, "file", sound)
    }
  }

  static func read(_ id: String, _ data: Data) throws -> String {
    guard let all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw Problem("\(Service.name(id)) sent something that could not be read.") }
    var text = all["text"] as? String
    if id == "deepgram" { text = (((all["results"] as? [String: Any])?["channels"] as? [[String: Any]])?.first?["alternatives"] as? [[String: Any]])?.first?["transcript"] as? String }
    guard let text else { throw Problem("\(Service.name(id)) sent something that could not be read.") }
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func words(_ id: String, _ sound: Data, names: [String], within seconds: Double) async throws -> String {
    let language = (Settings.language.isEmpty ? Locale.current : Locale(identifier: Settings.language)).language.languageCode?.identifier ?? "en"
    let request = try request(id, sound, names: names, language: language)
    return try await withThrowingTaskGroup(of: String.self) { group in
      group.addTask { let (data, response) = try await URLSession.shared.data(for: request); try Service.check(response, id); return try read(id, data) }
      group.addTask { try await Task.sleep(nanoseconds: UInt64(seconds * 1e9)); throw Problem("\(Service.name(id)) took too long.") }
      defer { group.cancelAll() }
      do { return try await group.next()! } catch let problem as Problem { throw problem } catch { throw Problem("\(Service.name(id)) could not be reached.") }
    }
  }

  static func post(_ url: URL, _ headers: [String: String]) -> URLRequest {
    var request = URLRequest(url: url, timeoutInterval: 20)
    request.httpMethod = "POST"
    headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
    return request
  }

  private static func multipart(_ url: URL, _ headers: [String: String], _ form: [(String, String)], _ file: String, _ sound: Data) -> URLRequest {
    let edge = "glide-\(UUID().uuidString)"
    var request = post(url, headers), body = Data()
    request.setValue("multipart/form-data; boundary=\(edge)", forHTTPHeaderField: "Content-Type")
    for (name, value) in form { body.append(Data("--\(edge)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)) }
    body.append(Data("--\(edge)\r\nContent-Disposition: form-data; name=\"\(file)\"; filename=\"sentence.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
    body.append(sound)
    body.append(Data("\r\n--\(edge)--\r\n".utf8))
    request.httpBody = body
    return request
  }
}

// ── Voice ────────────────────────────────────────────────────────────────

final class Voice: NSObject, AVSpeechSynthesizerDelegate {
  static let shared = Voice()
  var onTalk: (_ on: Bool, _ measured: Bool) -> Void = { _, _ in } // `measured`: onSound tells how loud it is
  var onSound: ([Float], Date) -> Void = { _, _ in }
  var trouble: (String) -> Void = { _ in }
  private(set) var talks = false { didSet { if talks != oldValue { onTalk(talks, mac == nil) } } }
  private var filePlayer: AVAudioPlayer?
  private var mac: AVSpeechSynthesizer? { didSet { if talks { onTalk(true, mac == nil) } } }
  private var engine: AVAudioEngine?, player: AVAudioPlayerNode?
  private var job: Task<Void, Never>?
  private var ahead: Task<Sound, Error>? // the rest of the answer, fetched while its beginning is heard
  private var arrived = false // all sound of that beginning is here. Some services take one request at a time
  private static let tenth = 0.1 // seconds in one piece of sound
  private static let reserve = 2 // pieces, before it begins to speak
  @MainActor private static var onlyFree = Date.distantPast // the paid voice wants credit: until then the free one speaks
  @MainActor private static var onlyFiles: Set<String> = [] // models that send no raw sound

  func say(_ text: String, with id: String = Settings.voice, failed: ((String) -> Void)? = nil, done: ((Double) -> Void)? = nil) {
    hush()
    let text = Voice.short(text)
    guard !id.isEmpty, !text.isEmpty else { return }
    begin(text, with: id, failed: failed, done: done)
  }

  private func begin(_ text: String, with id: String, failed: ((String) -> Void)? = nil, done: ((Double) -> Void)? = nil) {
    talks = true
    arrived = false
    if id == "mac" { speak(text); done?(0); return }
    let began = Date(), sound = ahead ?? Voice.fetching(text, id)
    ahead = nil
    job = Task { @MainActor [weak self] in
      do {
        let sound = try await withTaskCancellationHandler { try await sound.value } onCancel: { sound.cancel() }
        try Task.checkCancellation()
        try await self?.play(sound, id) { done?(Date().timeIntervalSince(began)) }
        self?.completed()
      } catch {
        guard !Task.isCancelled, let self else { return }
        self.close()
        let why = (error as? Problem)?.text ?? "\(Service.name(id)) could not be reached."
        if let failed { self.talks = false; failed(why) } else { self.trouble(why); self.speak(text) } // it still answers
      }
    }
  }

  private static func fetching(_ text: String, _ id: String) -> Task<Sound, Error> { Task.detached(priority: .userInitiated) { try await fetch(text, id) } }

  // Begin a spoken reply after one complete sentence. Keep at most one
  // continuation, and never speak a prefix twice or resume after hush().
  private var spokenPrefix = "", remainder = ""
  static func firstSentence(_ text: String) -> String? {
    let plain = String(text.prefix(280)).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    guard let end = plain.range(of: #"[.!?。！？](?=\s+\S)"#, options: .regularExpression) else { return nil }
    let first = String(plain[..<end.upperBound])
    guard first.count >= 12, first.range(of: #"(?:\b[A-Z]|\bMr|\bMs|\bDr|\bMrs|\be\.g|\bi\.e)\.$"#, options: .regularExpression) == nil else { return nil }
    return first
  }

  func startAnswer(_ first: String) {
    say(first)
    spokenPrefix = first
  }

  func finishAnswer(_ text: String) {
    let plain = Voice.short(text)
    guard !spokenPrefix.isEmpty, plain.hasPrefix(spokenPrefix) else { return }
    let rest = String(plain.dropFirst(spokenPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    spokenPrefix = ""
    if !talks { if !rest.isEmpty { say(rest) } }
    else if !rest.isEmpty {
      remainder = rest
      if arrived { fetchRest() }
    }
  }
  private func fetchRest() { if !remainder.isEmpty { ahead = Voice.fetching(remainder, Settings.voice) } }

  private func completed() {
    let rest = remainder
    remainder = ""
    if rest.isEmpty { talks = false } else { begin(rest, with: Settings.voice) }
  }

  func hush() {
    spokenPrefix = ""
    remainder = ""
    ahead?.cancel()
    ahead = nil
    job?.cancel()
    job = nil
    mac?.delegate = nil
    mac?.stopSpeaking(at: .immediate)
    mac = nil
    close()
    talks = false
  }

  // Nobody wants a page read out: the first sentences.
  static func short(_ text: String) -> String {
    let plain = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    guard plain.count > 280 else { return plain }
    let start = String(plain.prefix(280))
    if let end = start.lastIndex(where: { ".!?".contains($0) }), start.distance(from: start.startIndex, to: end) > 60 { return String(start[...end]) }
    return start + "…"
  }

  private func speak(_ text: String) {
    if testing != nil { FileHandle.standardError.write(Data("mac says: \(text)\n".utf8)); talks = false; return }
    let mac = AVSpeechSynthesizer(), words = AVSpeechUtterance(string: text)
    words.voice = AVSpeechSynthesisVoice(language: Settings.language.isEmpty ? AVSpeechSynthesisVoice.currentLanguageCode() : Settings.language.replacingOccurrences(of: "_", with: "-"))
    mac.delegate = self
    self.mac = mac
    talks = true
    mac.speak(words)
  }
  func speechSynthesizer(_ mac: AVSpeechSynthesizer, didFinish words: AVSpeechUtterance) { DispatchQueue.main.async { if self.mac === mac { self.mac = nil; self.completed() } } }

  // Fish Audio's voices are found by a number like this. With one of them, or with nothing
  // chosen at all, OpenRouter speaks with Fish: it is the one that begins to talk soonest,
  // and it has a free version for accounts without credit.
  static func isFish(_ voice: String) -> Bool { voice.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil }
  static func routed() -> (model: String, voice: String) {
    let model = Settings.own("voice openrouter model"), voice = Settings.own("voice openrouter")
    if !model.isEmpty { return (model, voice.isEmpty && model.hasPrefix("elevenlabs/") ? "george" : voice) }
    return voice.isEmpty || isFish(voice) ? ("fish-audio/s3-pro", voice) : ("elevenlabs/eleven-v3", voice)
  }

  // Raw speech is signed 16-bit mono. Compressed audio uses AVAudioPlayer.
  static func request(_ id: String, _ text: String, free: Bool = false, file: Bool = false) throws -> URLRequest {
    let key = try Service.key(id), chosen = Settings.own("voice \(id)")
    let url: String, headers: [String: String], body: [String: Any]
    switch id {
    case "openrouter":
      url = "https://openrouter.ai/api/v1/audio/speech"
      headers = ["Authorization": "Bearer \(key)"]
      let (model, voice) = routed()
      var all: [String: Any] = ["model": free && !model.hasSuffix(":free") ? model + ":free" : model, "input": text, "response_format": file ? "mp3" : "pcm"]
      if !voice.isEmpty { all["voice"] = voice }
      body = all
    case "groq":
      url = "https://api.groq.com/openai/v1/audio/speech"
      headers = ["Authorization": "Bearer \(key)"]
      let model = Settings.own("voice groq model")
      body = ["model": model.isEmpty ? "canopylabs/orpheus-v1-english" : model, "input": text, "voice": chosen.isEmpty ? "hannah" : chosen, "response_format": "mp3"]
    case "xai":
      url = "https://api.grok.com/v1/tts"
      headers = ["Authorization": "Bearer \(key)"]
      body = ["text": text, "voice_id": chosen.isEmpty ? "eve" : chosen, "output_format": ["codec": "pcm", "sample_rate": 24000]]
    case "azure":
      let region = Settings.own("azure region").lowercased()
      let voice = chosen.isEmpty ? "en-US-JennyNeural" : chosen
      guard region.range(of: #"^[a-z0-9]{2,40}$"#, options: .regularExpression) != nil,
            voice.range(of: #"^[a-zA-Z0-9-]{2,100}$"#, options: .regularExpression) != nil else {
        throw Problem("Enter the Azure speech region and a valid voice name.")
      }
      let escaped = text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
      var request = Hearing.post(try Service.url("https://\(region).tts.speech.microsoft.com/cognitiveservices/v1"),
        ["Ocp-Apim-Subscription-Key": key, "Content-Type": "application/ssml+xml", "User-Agent": "Glide",
         "X-Microsoft-OutputFormat": "raw-24khz-16bit-mono-pcm"])
      request.timeoutInterval = 6
      let language = voice.split(separator: "-").prefix(2).joined(separator: "-")
      request.httpBody = Data("<speak version='1.0' xml:lang='\(language)'><voice name='\(voice)'>\(escaped)</voice></speak>".utf8)
      return request
    case "elevenlabs":
      url = "https://api.elevenlabs.io/v1/text-to-speech/\(chosen.isEmpty ? "JBFqnCBsd6RMkjVDRZzb" : chosen.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")/stream?output_format=pcm_24000"
      headers = ["xi-api-key": key]
      body = ["text": text, "model_id": "eleven_flash_v2_5"]
    case "cartesia":
      url = "https://api.cartesia.ai/tts/bytes"
      headers = ["Authorization": "Bearer \(key)", "Cartesia-Version": "2026-08-14"]
      body = ["model_id": "sonic-3.6", "transcript": text, "voice": ["id": chosen.isEmpty ? "db6b0ed5-d5d3-463d-ae85-518a07d3c2b4" : chosen], "output_format": ["container": "raw", "encoding": "pcm_s16le", "sample_rate": 24000]]
    case "deepgram":
      url = "https://api.deepgram.com/v1/speak?model=\(chosen.isEmpty ? "aura-2-thalia-en" : chosen.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? "")&encoding=linear16&sample_rate=24000&container=none"
      headers = ["Authorization": "Token \(key)"]
      body = ["text": text]
    case "fish":
      url = "https://api.fish.audio/v1/tts"
      headers = ["Authorization": "Bearer \(key)", "model": free ? "s3-pro-free" : "s3-pro"]
      var all: [String: Any] = ["text": text, "format": "pcm", "sample_rate": 24000, "latency": "low"]
      if !chosen.isEmpty { all["reference_id"] = chosen }
      body = all
    default:
      url = Service.own("/audio/speech", Settings.own("voice address"))
      headers = key.isEmpty ? [:] : ["Authorization": "Bearer \(key)"]
      body = ["model": Settings.own("voice model"), "input": text, "voice": chosen, "response_format": "pcm"]
    }
    var request = Hearing.post(try Service.url(url), headers)
    request.timeoutInterval = 6
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: body)
    return request
  }

  private enum Sound { case raw(AsyncThrowingStream<[UInt8], Error>, rate: Double), file(Data) }

  // Everything that waits for the service, away from the main thread.
  private static func fetch(_ text: String, _ id: String) async throws -> Sound {
    let model = id == "openrouter" ? routed().model : id, fish = id == "fish" || model.hasPrefix("fish-audio/")
    var free = false
    if fish { free = await Date() < onlyFree }
    func whole() async throws -> Sound {
      let (data, response) = try await URLSession.shared.data(for: try request(id, text, free: free, file: true))
      try Service.check(response, id, data)
      return .file(data)
    }
    if id == "groq" { return try await whole() }
    if await onlyFiles.contains(model) { return try await whole() }
    var (bytes, response) = try await URLSession.shared.bytes(for: try request(id, text, free: free))
    var code: Int { (response as? HTTPURLResponse)?.statusCode ?? 0 }
    if fish, !free, code == 402 {
      free = true
      await MainActor.run { onlyFree = Date().addingTimeInterval(600) }
      (bytes, response) = try await URLSession.shared.bytes(for: try request(id, text, free: true))
    }
    if code != 200 {
      var said = Data()
      for try await byte in bytes { said.append(byte); if said.count > 4000 { break } }
      do { try Service.check(response, id, said) } catch {
        // It may only not know this kind of sound: then the whole of it as a file.
        guard id == "openrouter", [400, 415, 422].contains(code), !((error as? Problem)?.text ?? "").contains("voice ID") else { throw error }
        let sound = try await whole()
        _ = await MainActor.run { onlyFiles.insert(model) }
        return sound
      }
    }
    guard !["audio/mpeg", "application/json", "text/html", "audio/ogg", "audio/flac"].contains(response.mimeType ?? "") else {
      throw Problem("The voice did not return PCM audio. Check the model and format.")
    }
    // "audio/pcm;rate=44100": played at another speed it would be somebody else's voice.
    let kind = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
    let rate = kind.range(of: #"rate=\d+"#, options: .regularExpression).flatMap { Double(kind[$0].dropFirst(5)) }.flatMap { (8000...96000).contains($0) ? $0 : nil } ?? 24000
    return .raw(pieces(bytes, of: Int(rate * tenth) * 2), rate: rate)
  }

  // A second of speech is close to a hundred thousand bytes, and they come one by one. Taken on the
  // main thread, that kept all of Glide busy and left holes in the voice.
  private static func pieces(_ bytes: URLSession.AsyncBytes, of size: Int) -> AsyncThrowingStream<[UInt8], Error> {
    AsyncThrowingStream { out in
      let job = Task.detached(priority: .userInitiated) {
        do {
          var piece = [UInt8]()
          for try await byte in bytes {
            piece.append(byte)
            if piece.count == size { out.yield(piece); piece.removeAll(keepingCapacity: true) }
          }
          out.yield(piece)
          out.finish()
        } catch { out.finish(throwing: error) }
      }
      out.onTermination = { _ in job.cancel() }
    }
  }

  @MainActor private func play(_ sound: Sound, _ id: String, _ first: () -> Void) async throws {
    switch sound {
    case .file(let data): try await play(data, id, first)
    case .raw(let pieces, let rate): try await play(pieces, rate, id, first)
    }
    try Task.checkCancellation()
    close()
  }

  @MainActor private func play(_ data: Data, _ id: String, _ first: () -> Void) async throws {
    guard let audio = try? AVAudioPlayer(data: data), audio.duration > 0 else { throw Problem("The service did not return playable audio.") }
    if testing != nil { audio.volume = 0 }
    audio.isMeteringEnabled = true
    filePlayer = audio
    guard audio.play() else { throw Problem("Could not start the voice.") }
    arrived = true
    fetchRest()
    first()
    if testing != nil { FileHandle.standardError.write(Data("said \(id) file \(String(format: "%.2f", audio.duration))\n".utf8)) }
    while audio.isPlaying {
      audio.updateMeters()
      onSound([audio.averagePower(forChannel: 0)], Date())
      try await Task.sleep(nanoseconds: 40_000_000)
    }
  }

  @MainActor private func play(_ pieces: AsyncThrowingStream<[UInt8], Error>, _ rate: Double, _ id: String, _ first: () -> Void) async throws {
    var waiting: [[UInt8]] = [], ends = Date.distantPast, heard = 0, reserve = Voice.reserve
    func hand() async throws {
      if player == nil { if waiting[0].starts(with: Array("RIFF".utf8)) { waiting[0].removeFirst(44) }; try await open(rate); first() } else if Date() > ends { reserve *= 2 }
      let count = waiting.reduce(0) { $0 + schedule($1, rate) }
      waiting = []
      heard += count
      ends = max(ends, Date()).addingTimeInterval(Double(count) / rate)
    }
    for try await piece in pieces {
      waiting.append(piece)
      // Nothing left to hear: gather some first, and more each time, or a slow line chops the voice to bits.
      if Date() < ends || waiting.count >= reserve { try await hand() }
    }
    try Task.checkCancellation()
    arrived = true
    fetchRest()
    guard player != nil || waiting.reduce(0, { $0 + $1.count }) > 1000 else { throw Problem("\(Service.name(id)) sent no sound.") }
    if !waiting.isEmpty { try await hand() }
    guard let player, let end = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!, frameCapacity: AVAudioFrameCount(rate * Voice.tenth)) else { return }
    end.frameLength = end.frameCapacity // a breath of silence, so the last sound is not cut
    await player.scheduleBuffer(end, completionCallbackType: .dataPlayedBack)
    if testing != nil { FileHandle.standardError.write(Data("said \(id) \(heard) at \(Int(rate))\n".utf8)) }
  }

  // Waking the speakers takes a fifth of a second: not on the main thread.
  @MainActor private func open(_ rate: Double) async throws {
    let (engine, player) = try await Task.detached(priority: .userInitiated) { [weak self] in
      let engine = AVAudioEngine(), player = AVAudioPlayerNode()
      engine.attach(player)
      engine.connect(player, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
      if testing != nil { engine.mainMixerNode.outputVolume = 0 } // tests are silent
      engine.mainMixerNode.installTap(onBus: 0, bufferSize: AVAudioFrameCount(rate / 10), format: nil) { buffer, _ in self?.onSound(buffer.levels, Date()) }
      try engine.start()
      player.play()
      return (engine, player)
    }.value
    guard !Task.isCancelled else { engine.stop(); throw CancellationError() }
    (self.engine, self.player) = (engine, player)
  }

  private func schedule(_ bytes: [UInt8], _ rate: Double) -> Int {
    let count = bytes.count / 2
    guard count > 0 else { return 0 }
    guard let player, let buffer = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!, frameCapacity: AVAudioFrameCount(count)), let out = buffer.floatChannelData?[0] else { return count }
    buffer.frameLength = AVAudioFrameCount(count)
    for index in 0..<count { out[index] = Float(Int16(bitPattern: UInt16(bytes[2 * index]) | UInt16(bytes[2 * index + 1]) << 8)) / 32768 }
    player.scheduleBuffer(buffer, completionHandler: nil)
    return count
  }

  private func close() { filePlayer?.stop(); filePlayer = nil; player?.stop(); engine?.stop(); player = nil; engine = nil }
}
