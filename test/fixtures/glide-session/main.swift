// Run the production session controller without windows, permissions or input.
final class Companion {
  var onClose: () -> Void = {}
  var installing = false
  var starts: [GlideSession.Open] = []
  var shortcuts = 0, shows = 0, stops = 0
  func start(_ reason: GlideSession.Open) { starts.append(reason) }
  func shortcut() { shortcuts += 1 }
  func show(typing: Bool) { precondition(typing); shows += 1 }
  func quit() { stops += 1 }
}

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

for origin in [CGPoint.zero, CGPoint(x: -1728, y: 910), CGPoint(x: 700, y: -1117)] {
  for top in [0, 24, 38] {
    for inset in [CGFloat(0), 38] {
      let display = CGRect(origin: origin, size: CGSize(width: 1728, height: 1117))
      var area = display
      area.size.height -= CGFloat(top)
      for size in [CGSize(width: 174, height: 33), CGSize(width: 300, height: 72), CGSize(width: 319, height: 400)] {
        let rect = Notch.frame(display: display, visible: area, inset: inset, size: size)
        precondition(area.contains(rect) && rect.maxY <= display.maxY - inset)
        precondition(abs(rect.midX - display.midX) <= 0.5)
      }
    }
  }
}
precondition(Notch.isAnswer(task: "What's my name", text: "Sam", actions: 1))
precondition(Notch.isAnswer(task: "Tell me about my meeting", text: "Friday at noon.", actions: 3))
precondition(Notch.isAnswer(task: "Read this", text: String(repeating: "a",count: 120), actions: 2))
precondition(!Notch.isAnswer(task: "Open Mail", text: "Opened Mail.", actions: 1))
precondition(!Notch.isAnswer(task: "Ask me?", text: "Done.", actions: 0))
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

enum Engine { static var folder: String { CommandLine.arguments[1] } }
struct Problem: Error { let text: String; init(_ text: String) { self.text = text } }
precondition(testing != nil)
precondition(Settings.providers.count >= 19)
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
    precondition(data["voice"] as? String == "george" && data["response_format"] as? String == "mp3")
  }
  if service.id == "groq" { precondition(data["voice"] as? String == "hannah") }
  if service.id == "xai" { precondition(data["voice_id"] as? String == "eve") }
}
Settings.defaults.setVolatileDomain(["speech router format":"pcm", "speech voice openrouter model":"demo/model", "speech voice openrouter":"demoVoice"],forName:UserDefaults.argumentDomain)
let request = try Voice.request("openrouter","hi")
let object = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:String]
precondition(object["model"] == "demo/model" && object["voice"] == "demoVoice" && object["response_format"] == "pcm")
for code in [401,402,403,429,500] {
  do {
    try Service.check(HTTPURLResponse(url:request.url!,statusCode:code,httpVersion:nil,headerFields:nil)!, "openrouter")
    fatalError("unexpected success")
  } catch is Problem {}
}
