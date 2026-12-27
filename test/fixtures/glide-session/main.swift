// Run the production session controller without windows, permissions or input.
final class Companion {
  var onClose: () -> Void = {}
  var installing = false
  var starts: [GlideSession.Open] = []
  var shortcuts = 0, holds = 0, shows = 0, stops = 0
  func start(_ reason: GlideSession.Open) { starts.append(reason) }
  func shortcut() { shortcuts += 1 }
  func hold(_ on: Bool) { precondition(on); holds += 1 }
  func show(typing: Bool) { precondition(typing); shows += 1 }
  func quit() { stops += 1 }
}

if CommandLine.arguments.contains("speak") { speakAnswer() }

var closes = 0
let session = GlideSession { closes += 1 }
weak var previous: Companion?
do {
  let first = session.open(.launch)
  previous = first
  precondition(first.starts == [.launch])
  first.onClose()
  precondition(closes == 1)
  precondition(session.open(.shortcut) === first && first.shortcuts == 1)
  precondition(session.open(.hold) === first && first.holds == 1 && first.shortcuts == 1)
  precondition(session.open(.reopen) === first && first.shows == 1)
  first.installing = true
  precondition(session.close(keepShortcut: true) == .installing)
  precondition(first.stops == 0 && session.current === first)
  first.installing = false
  precondition(session.close(keepShortcut: true) == .shortcutOnly)
  precondition(first.stops == 1 && session.current == nil)
}
precondition(previous == nil)
for _ in 0..<100 {
  let fresh = session.open(.shortcut)
  precondition(fresh.starts == [.shortcut] && fresh.shortcuts == 0)
  precondition(session.close(keepShortcut: true) == .shortcutOnly)
  precondition(fresh.stops == 1 && session.current == nil)
}
// Held down after Quit, the shortcut opens Glide and listens at once.
let called = session.open(.hold)
precondition(called.starts == [.hold] && called.holds == 0)
precondition(session.close(keepShortcut: true) == .shortcutOnly)
let reopened = session.open(.reopen)
precondition(reopened.starts == [.reopen])
precondition(session.close(keepShortcut: false) == .terminate)
precondition(session.close(keepShortcut: true) == .shortcutOnly)
precondition(session.close(keepShortcut: true) == .terminate)

import Foundation

for suggestion in ["", "Open Notes", "Find a packing list"] {
  let first = FirstTask()
  var submitted: [String] = []
  first.choose(suggestion) { word in
    submitted.append(word)
    first.choose(word) { submitted.append($0) }
  }
  first.choose(suggestion) { submitted.append($0) }
  precondition(submitted == [suggestion])
}

import Security

// The key file: private to this account, whole after every change, never empty.
let vaultFolder = FileManager.default.temporaryDirectory.appendingPathComponent("glide-vault-\(getpid())")
let vault = Credentials.Vault(file: vaultFolder.appendingPathComponent("keys.json"))
precondition(vault.all().isEmpty)
for (name, key) in [("deepseek", "one"), ("speech groq", "two"), ("deepseek", "three")] { precondition(vault.set(name, key)) }
precondition(vault.all() == ["deepseek": "three", "speech groq": "two"])
let modes = [vault.file, vaultFolder].map { (try! FileManager.default.attributesOfItem(atPath: $0.path)[.posixPermissions] as! NSNumber).intValue }
precondition(modes == [0o600, 0o700])
precondition(try! FileManager.default.contentsOfDirectory(atPath: vaultFolder.path) == ["keys.json"])
try! FileManager.default.removeItem(at: vaultFolder)
var unlocks = 0, writes = 0
let blockedStore = Credentials(inspect: { _ in true }, read: { _ in .unavailable },
  write: { _, key in writes += 1; return key == "permanent" },
  unlock: { _ in unlocks += 1; return unlocks == 1 ? .unavailable : .value("approved") })
DispatchQueue.concurrentPerform(iterations: 100) { _ in
  precondition(blockedStore.key("deepseek") == .unavailable)
}
precondition(unlocks == 0)
blockedStore.retry("deepseek")
for _ in 0..<100 { precondition(blockedStore.key("deepseek") == .unavailable) }
precondition(unlocks == 1)
blockedStore.retry("deepseek")
precondition(blockedStore.key("deepseek") == .value("approved"))
blockedStore.retry("deepseek")
precondition(blockedStore.key("deepseek") == .value("approved") && unlocks == 2)
for name in ["deepseek", "speech deepseek"] {
  precondition(blockedStore.save(name, for: name, sessionOnly: true))
  blockedStore.retry(name)
  precondition(blockedStore.contains(name) && blockedStore.sessionOnly(name))
  precondition(blockedStore.key(name) == .value(name))
}
precondition(writes == 0 && unlocks == 2)
precondition(!blockedStore.save("blocked", for: "deepseek") && blockedStore.sessionOnly("deepseek"))
precondition(blockedStore.save("permanent", for: "deepseek") && !blockedStore.sessionOnly("deepseek"))
precondition(blockedStore.key("speech deepseek") == .value("speech deepseek"))

// Fake Keychain. Rendering, simultaneous callers, cancellation, deliberate
// retry and replacement never read or modify a real login keychain.
var inspections = 0, reads = 0, allowed = false
let store = Credentials(inspect: { name in
  inspections += 1
  return name == "provider"
}, read: { name in
  reads += 1
  if name == "none" { return .missing }
  return allowed ? .value(name) : .unavailable
}, write: { _, key in key != "reject" })
for _ in 0..<500 { precondition(store.contains("provider")) }
precondition(inspections == 1 && reads == 0)
DispatchQueue.concurrentPerform(iterations: 50) { _ in precondition(store.key("provider") == .unavailable) }
precondition(reads == 1)
allowed = true
precondition(store.key("provider") == .unavailable)
store.retry("provider")
DispatchQueue.concurrentPerform(iterations: 50) { _ in precondition(store.key("provider") == .value("provider")) }
precondition(reads == 2)
store.retry("provider")
precondition(store.key("provider") == .value("provider") && reads == 2)
precondition(store.key("speech provider") == .value("speech provider"))
precondition(store.key("none") == .missing && !store.contains("none"))
precondition(store.save("updated", for: "provider"))
precondition(!store.save("reject", for: "provider") && store.key("provider") == .value("updated"))
precondition(store.key("speech provider") == .value("speech provider") && reads == 4)
precondition(Notch.isAnswer(task: "What's my name", text: "Sam", actions: 1))
precondition(Notch.isAnswer(task: "Tell me about my meeting", text: "Friday at noon.", actions: 3))
precondition(Notch.isAnswer(task: "Read this", text: String(repeating: "a",count: 120), actions: 2))
precondition(!Notch.isAnswer(task: "Open Mail", text: "Opened Mail.", actions: 1))
precondition(!Notch.isAnswer(task: "Ask me?", text: "Done.", actions: 0))
precondition(Voice.firstSentence("Some words without punctuation") == nil)
precondition(Voice.firstSentence("The value is 3.14 radians. Another sentence") == "The value is 3.14 radians.")
precondition(Voice.firstSentence("A result from Dr. Smith is ready.") == nil)
precondition(Voice.firstSentence("A sentence on\nseveral lines. More") == "A sentence on several lines.")
precondition(Voice.firstSentence("One complete sentence.") == nil)
var gate = SpeechGate()
for _ in 0..<100 { gate.hear(-75, seconds: 0.05); precondition(!gate.talking) }
gate.hear(-35, seconds: 0.05)
precondition(!gate.talking)
gate.hear(-75, seconds: 0.05)
for _ in 0..<3 { gate.hear(-58, seconds: 0.05) }
precondition(gate.talking)
for _ in 0..<12 { gate.hear(-61, seconds: 0.05); precondition(gate.talking) }
for _ in 0..<7 { gate.hear(-76, seconds: 0.05) }
precondition(!gate.talking)
for _ in 0..<1800 { gate.hear(-49, seconds: 0.05) }
precondition(!gate.talking)
precondition(SpeechGate.join("Open", "Mail") == "Open Mail")
precondition(SpeechGate.join("I", "’ll") == "I’ll")
precondition(SpeechGate.join("Notes", ", please") == "Notes, please")
precondition(SpeechGate.join("お", "はよう") == "おはよう")

struct Problem: Error { let text: String; init(_ text: String) { self.text = text } }
precondition(testing != nil)
precondition(Settings.providers.count >= 19)
Settings.defaults.setVolatileDomain(["model": "deepseek:fixture"], forName: UserDefaults.argumentDomain)
func waitFor(_ condition: () -> Bool) {
  let end = Date(timeIntervalSinceNow: 3)
  while !condition() && Date() < end { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
  precondition(condition())
}
let gateKey = DispatchSemaphore(value: 0)
var attempts = 0
let fixture = Credentials(inspect: { _ in true }, read: { account in
  precondition(account == "deepseek")
  attempts += 1
  precondition(gateKey.wait(timeout: .now() + 4) == .success)
  return attempts == 1 ? .unavailable : .value("fixture-key")
}, write: { _,_ in false })
let engine = Engine(loadKey: fixture.key)
var received: [String] = []
engine.onMessage = { event in
  precondition(event["valid"] as? Bool != false)
  received.append(event["type"] as! String)
}
engine.prime()
engine.send(["type": "find"])
waitFor { received == ["find"] }
precondition(!engine.waitingForAccess && attempts == 0)
engine.send(["type":"prepare"])
engine.send(["type":"submit", "text":"discard this"])
gateKey.signal()
waitFor { received.last == "state" }
engine.send(["type":"check"])
waitFor { received.last == "checked" }
precondition(attempts == 1)
fixture.retry("deepseek")
engine.send(["type":"words", "text":"discard dictated command"])
engine.send(["type":"typing"])
engine.send(["type":"check"])
gateKey.signal()
waitFor { received.last == "check" }
precondition(received == ["find", "state", "checked", "setup", "typing", "check"] && attempts == 2)
engine.stop()
engine.send(["type":"submit", "text":"first fresh command"])
waitFor { received.last == "submit" }
precondition(received.suffix(2) == ["setup", "submit"] && attempts == 2)
engine.stop()

// Stopping while the dialog is open must also discard its pending input.
let canceled = Engine(loadKey: { _ in
  precondition(gateKey.wait(timeout: .now() + 4) == .success)
  return .value("fixture-key")
})
var events: [String] = []
canceled.onMessage = { events.append($0["type"] as! String) }
canceled.send(["type":"submit", "text":"canceled"])
canceled.send(["type":"stop"])
gateKey.signal()
canceled.send(["type":"find"])
waitFor { events.last == "find" }
precondition(events == ["find"] && !canceled.waitingForAccess)
canceled.stop()
precondition(Settings.valid("https://example.com/chat/completions"))
precondition(Settings.valid("http://127.0.0.1:8080/v1/chat/completions"))
precondition(!Settings.valid("http://example.com/chat/completions"))
precondition(!Settings.valid("https://example.com@other.com/v1"))
precondition(!Settings.valid("https://localhost/v1?key=private"))
precondition(!Settings.needsKey("lmstudio:local"))
precondition(Settings.needsKey("xai:grok-4.7"))
Settings.defaults.setVolatileDomain(["speech azure region":"eastus", "speech voice address":"https://example.com", "speech ears address":"https://example.com"], forName: UserDefaults.argumentDomain)
let sample = Hearing.wav([123, -300], rate:16000)
for service in Service.ears {
  let request = try Hearing.request(service.id, sample, names:["Glide"], language:"en")
  precondition(request.httpMethod == "POST" && request.url?.scheme == "https" && request.httpBody != nil)
  if service.id == "openrouter" {
    let data = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String:Any]
    let audio = data["input_audio"] as! [String:String]
    precondition(data["model"] as? String == "openai/whisper-1" && Data(base64Encoded: audio["data"]!) == sample)
    precondition(request.url?.path == "/api/v1/audio/transcriptions")
  }
  if ["mistral","xai","openrouter"].contains(service.id) {
    let words = try Hearing.read(service.id, Data(#"{"text":" Open Mail "}"#.utf8))
    precondition(words == "Open Mail")
    precondition(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-key")
  }
}
for service in Service.voices {
  let request = try Voice.request(service.id, "Hello <world> & Glide")
  precondition(request.httpMethod == "POST" && request.url?.scheme == "https")
  if service.id == "azure" {
    precondition(request.url?.host == "eastus.tts.speech.microsoft.com")
    precondition(String(decoding:request.httpBody!, as:UTF8.self).contains("Hello &lt;world&gt; &amp; Glide"))
    continue
  }
  let data = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String:Any]
  if service.id == "openrouter" {
    precondition(request.url?.absoluteString == "https://openrouter.ai/api/v1/audio/speech")
    precondition(data["model"] as? String == "fish-audio/s3-pro" && data["voice"] == nil && data["response_format"] as? String == "pcm")
  }
  if service.id == "groq" { precondition(data["voice"] as? String == "hannah") }
  if service.id == "xai" { precondition(data["voice_id"] as? String == "eve") }
}
// A pasted Fish voice is all it takes; another name belongs to the model it always belonged to.
for (voice, model) in [("380f5c79a37a4ec39d3c0934ebc42222", "fish-audio/s3-pro"), ("george", "elevenlabs/eleven-v3")] {
  Settings.defaults.setVolatileDomain(["speech voice openrouter": voice], forName: UserDefaults.argumentDomain)
  let asked = try JSONSerialization.jsonObject(with: Voice.request("openrouter", "hi").httpBody!) as! [String: String]
  precondition(asked["model"] == model && asked["voice"] == voice, "\(asked)")
  let free = try JSONSerialization.jsonObject(with: Voice.request("openrouter", "hi", free: true, file: true).httpBody!) as! [String: String]
  precondition(free["model"] == model + ":free" && free["response_format"] == "mp3")
}
Settings.defaults.setVolatileDomain(["speech voice openrouter model":"demo/model", "speech voice openrouter":"demoVoice"],forName:UserDefaults.argumentDomain)
let request = try Voice.request("openrouter","hi")
let object = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:String]
precondition(object["model"] == "demo/model" && object["voice"] == "demoVoice" && object["response_format"] == "pcm")
for code in [401,402,403,429,500] {
  do {
    try Service.check(HTTPURLResponse(url:request.url!,statusCode:code,httpVersion:nil,headerFields:nil)!, "openrouter")
    fatalError("unexpected success")
  } catch is Problem {}
}
do {
  try Service.check(HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!, "openrouter", Data(#"{"error":{"message":"HTTP 400: Reference not found","code":400}}"#.utf8))
  fatalError("unexpected success")
} catch let problem as Problem { precondition(problem.text.contains("does not know this voice"), problem.text) }

// QA mode reports what would be spoken without using a speaker or network.
Settings.defaults.setVolatileDomain(["voice": "mac"], forName: UserDefaults.argumentDomain)
let voice = Voice.shared
var starts = 0
voice.onTalk = { on, _ in if on { starts += 1 } }
voice.startAnswer("First sentence.")
voice.finishAnswer("First sentence. Second sentence.")
voice.finishAnswer("First sentence. Second sentence.")
precondition(starts == 2)
voice.startAnswer("Another sentence.")
voice.hush()
voice.finishAnswer("Another sentence. Never spoken.")
precondition(starts == 3)

// Two parts of an answer, silent, from a service that sends each at once. The voice must leave the main thread free,
// where everything is drawn, and it is one speech, not two.
func speakAnswer() -> Never {
  Settings.defaults.setVolatileDomain(["voice": "own", "speech voice address": "http://service", "speech voice model": "m"], forName: UserDefaults.argumentDomain)
  func used() -> Double { var time = timespec(); clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time); return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9 }
  let began = Date(), before = used()
  var talks: [Bool] = []
  Voice.shared.trouble = { print("not spoken here: \($0)"); exit(0) } // a Mac without speakers
  Voice.shared.onTalk = { on, _ in
    talks.append(on)
    guard !on else { return }
    let took = Date().timeIntervalSince(began), busy = used() - before
    precondition(talks == [true, false], "\(talks)")
    precondition(took > 4 && took < 8, "4 s of speech took \(took) s")
    precondition(busy < 0.4, "the main thread was busy for \(busy) s")
    exit(0)
  }
  Voice.shared.startAnswer("A first sentence.")
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Voice.shared.finishAnswer("A first sentence. And the rest.") }
  RunLoop.main.run()
  fatalError()
}
